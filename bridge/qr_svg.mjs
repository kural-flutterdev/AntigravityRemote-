// Pure JS ISO/IEC 18004 QR Code generator (Byte mode, ECC Level L, Versions 1..12)

const EXP = new Uint8Array(512);
const LOG = new Uint8Array(256);
(() => {
  let x = 1;
  for (let i = 0; i < 255; i += 1) {
    EXP[i] = x;
    LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i += 1) {
    EXP[i] = EXP[i - 255];
  }
})();

function gfMul(a, b) {
  if (a === 0 || b === 0) return 0;
  return EXP[LOG[a] + LOG[b]];
}

function rsGeneratorPoly(ecLen) {
  let poly = [1];
  for (let i = 0; i < ecLen; i += 1) {
    const next = new Array(poly.length + 1).fill(0);
    const factor = EXP[i];
    for (let j = 0; j < poly.length; j += 1) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], factor);
    }
    poly = next;
  }
  return poly;
}

function rsEncode(data, ecLen) {
  const gen = rsGeneratorPoly(ecLen);
  const res = new Uint8Array(data.length + ecLen);
  res.set(data, 0);
  for (let i = 0; i < data.length; i += 1) {
    const coef = res[i];
    if (coef === 0) continue;
    for (let j = 1; j < gen.length; j += 1) {
      res[i + j] ^= gfMul(gen[j], coef);
    }
  }
  return res.slice(data.length);
}

// Level L specs for versions 1..12: [totalDataCodewords, ecPerBlock, g1Blocks, g1Data, g2Blocks, g2Data]
const VERSION_L = {
  1:  [19,  7, 1, 19, 0, 0],
  2:  [34, 10, 1, 34, 0, 0],
  3:  [55, 15, 1, 55, 0, 0],
  4:  [80, 20, 1, 80, 0, 0],
  5:  [108, 26, 1, 108, 0, 0],
  6:  [136, 18, 2, 68, 0, 0],
  7:  [156, 20, 2, 78, 0, 0],
  8:  [194, 24, 2, 97, 0, 0],
  9:  [232, 30, 2, 116, 0, 0],
  10: [274, 18, 2, 68, 2, 69],
  11: [324, 20, 4, 81, 0, 0],
  12: [370, 24, 2, 92, 2, 93],
};

const ALIGNMENT_POS = {
  1: [],
  2: [6, 18],
  3: [6, 22],
  4: [6, 26],
  5: [6, 30],
  6: [6, 34],
  7: [6, 22, 38],
  8: [6, 24, 42],
  9: [6, 26, 46],
  10: [6, 28, 50],
  11: [6, 30, 54],
  12: [6, 32, 58],
};

const VERSION_INFO = {
  7: 0x07c94,
  8: 0x085bc,
  9: 0x09a99,
  10: 0x0a4d3,
  11: 0x0bbf6,
  12: 0x0c762,
};

// Format strings for EC Level L (01) and masks 0..7
const FORMAT_L = [
  0x77c4, 0x72f3, 0x7daa, 0x789d,
  0x662f, 0x6318, 0x6c41, 0x6976,
];

function chooseVersion(byteLen) {
  for (let v = 1; v <= 12; v += 1) {
    const countBits = v <= 9 ? 8 : 16;
    const totalBits = 4 + countBits + byteLen * 8;
    const maxDataBytes = VERSION_L[v][0];
    if (totalBits <= maxDataBytes * 8) return v;
  }
  throw new Error('Payload too long for QR v1..v12');
}

function encodeCodewords(bytes, version) {
  const [totalData, ecLen, b1, d1, b2, d2] = VERSION_L[version];
  const bits = [];
  const pushBits = (val, len) => {
    for (let i = len - 1; i >= 0; i -= 1) bits.push((val >> i) & 1);
  };

  pushBits(0b0100, 4); // Byte mode
  pushBits(bytes.length, version <= 9 ? 8 : 16);
  for (const b of bytes) pushBits(b, 8);

  const maxBits = totalData * 8;
  const term = Math.min(4, maxBits - bits.length);
  pushBits(0, term);
  while (bits.length % 8 !== 0) bits.push(0);

  const dataBytes = [];
  for (let i = 0; i < bits.length; i += 8) {
    let val = 0;
    for (let j = 0; j < 8; j += 1) val = (val << 1) | bits[i + j];
    dataBytes.push(val);
  }
  let padIdx = 0;
  while (dataBytes.length < totalData) {
    dataBytes.push(padIdx % 2 === 0 ? 0xec : 0x11);
    padIdx += 1;
  }

  const dataBlocks = [];
  const ecBlocks = [];
  let offset = 0;
  for (let i = 0; i < b1; i += 1) {
    const blk = Uint8Array.from(dataBytes.slice(offset, offset + d1));
    offset += d1;
    dataBlocks.push(blk);
    ecBlocks.push(rsEncode(blk, ecLen));
  }
  for (let i = 0; i < b2; i += 1) {
    const blk = Uint8Array.from(dataBytes.slice(offset, offset + d2));
    offset += d2;
    dataBlocks.push(blk);
    ecBlocks.push(rsEncode(blk, ecLen));
  }

  const out = [];
  const maxD = Math.max(d1, d2);
  for (let i = 0; i < maxD; i += 1) {
    for (const blk of dataBlocks) {
      if (i < blk.length) out.push(blk[i]);
    }
  }
  for (let i = 0; i < ecLen; i += 1) {
    for (const blk of ecBlocks) out.push(blk[i]);
  }
  return out;
}

function buildMatrix(version, codewords) {
  const size = version * 4 + 17;
  const grid = Array.from({ length: size }, () => new Int8Array(size)); // 0 empty, 1 light, 2 dark
  const isFunc = Array.from({ length: size }, () => new Uint8Array(size));

  const setFunc = (r, c, dark) => {
    if (r < 0 || c < 0 || r >= size || c >= size) return;
    grid[r][c] = dark ? 2 : 1;
    isFunc[r][c] = 1;
  };

  const drawFinder = (r0, c0) => {
    for (let r = -1; r <= 7; r += 1) {
      for (let c = -1; c <= 7; c += 1) {
        const rr = r0 + r;
        const cc = c0 + c;
        if (rr < 0 || cc < 0 || rr >= size || cc >= size) continue;
        const inBox = r >= 0 && r <= 6 && c >= 0 && c <= 6;
        const dark = inBox && (
          r === 0 || r === 6 || c === 0 || c === 6 ||
          (r >= 2 && r <= 4 && c >= 2 && c <= 4)
        );
        setFunc(rr, cc, dark);
      }
    }
  };

  drawFinder(0, 0);
  drawFinder(0, size - 7);
  drawFinder(size - 7, 0);

  // Timing patterns
  for (let i = 8; i < size - 8; i += 1) {
    setFunc(6, i, i % 2 === 0);
    setFunc(i, 6, i % 2 === 0);
  }

  // Dark module
  setFunc(size - 8, 8, true);

  // Alignment patterns
  const align = ALIGNMENT_POS[version];
  for (const r0 of align) {
    for (const c0 of align) {
      if ((r0 === 6 && c0 === 6) || (r0 === 6 && c0 === size - 7) || (r0 === size - 7 && c0 === 6)) {
        continue;
      }
      for (let r = -2; r <= 2; r += 1) {
        for (let c = -2; c <= 2; c += 1) {
          const dark = Math.abs(r) === 2 || Math.abs(c) === 2 || (r === 0 && c === 0);
          setFunc(r0 + r, c0 + c, dark);
        }
      }
    }
  }

  // Reserve format info cells
  for (let i = 0; i < 9; i += 1) {
    if (i !== 6) {
      isFunc[8][i] = 1;
      isFunc[i][8] = 1;
    }
  }
  for (let i = 0; i < 8; i += 1) {
    isFunc[8][size - 1 - i] = 1;
    isFunc[size - 1 - i][8] = 1;
  }

  // Version info (v >= 7)
  if (version >= 7) {
    const bits = VERSION_INFO[version];
    for (let i = 0; i < 18; i += 1) {
      const dark = ((bits >> i) & 1) === 1;
      const a = Math.floor(i / 3);
      const b = size - 11 + (i % 3);
      setFunc(a, b, dark);
      setFunc(b, a, dark);
    }
  }

  // Place data bits
  const dataBits = [];
  for (const cw of codewords) {
    for (let b = 7; b >= 0; b -= 1) dataBits.push((cw >> b) & 1);
  }

  let bitIdx = 0;
  let upward = true;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right -= 1;
    for (let vert = 0; vert < size; vert += 1) {
      const r = upward ? size - 1 - vert : vert;
      for (let lr = 0; lr < 2; lr += 1) {
        const c = right - lr;
        if (!isFunc[r][c]) {
          const bit = bitIdx < dataBits.length ? dataBits[bitIdx] : 0;
          bitIdx += 1;
          grid[r][c] = bit ? 2 : 1;
        }
      }
    }
    upward = !upward;
  }

  const maskFn = [
    (r, c) => (r + c) % 2 === 0,
    (r) => r % 2 === 0,
    (_, c) => c % 3 === 0,
    (r, c) => (r + c) % 3 === 0,
    (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0,
    (r, c) => ((r * c) % 2) + ((r * c) % 3) === 0,
    (r, c) => (((r * c) % 2) + ((r * c) % 3)) % 2 === 0,
    (r, c) => (((r + c) % 2) + ((r * c) % 3)) % 2 === 0,
  ];

  const writeFormat = (mGrid, maskIdx) => {
    const fmt = FORMAT_L[maskIdx];
    for (let i = 0; i < 15; i += 1) {
      const dark = ((fmt >> i) & 1) === 1;
      const val = dark ? 2 : 1;
      if (i < 6) mGrid[8][i] = val;
      else if (i < 8) mGrid[8][i + 1] = val;
      else mGrid[8][size - 15 + i] = val;

      if (i < 8) mGrid[size - 1 - i][8] = val;
      else if (i < 9) mGrid[15 - i][8] = val;
      else mGrid[14 - i][8] = val;
    }
  };

  const penalty = (mGrid) => {
    let score = 0;
    const isDark = (r, c) => mGrid[r][c] === 2;
    // N1: 5+ consecutive same color
    for (let r = 0; r < size; r += 1) {
      let runR = 1;
      let runC = 1;
      for (let i = 1; i < size; i += 1) {
        if (isDark(r, i) === isDark(r, i - 1)) runR += 1;
        else {
          if (runR >= 5) score += 3 + (runR - 5);
          runR = 1;
        }
        if (isDark(i, r) === isDark(i - 1, r)) runC += 1;
        else {
          if (runC >= 5) score += 3 + (runC - 5);
          runC = 1;
        }
      }
      if (runR >= 5) score += 3 + (runR - 5);
      if (runC >= 5) score += 3 + (runC - 5);
    }
    // N2: 2x2 blocks
    for (let r = 0; r < size - 1; r += 1) {
      for (let c = 0; c < size - 1; c += 1) {
        const d = isDark(r, c);
        if (d === isDark(r, c + 1) && d === isDark(r + 1, c) && d === isDark(r + 1, c + 1)) {
          score += 3;
        }
      }
    }
    // N4: dark ratio
    let darkCount = 0;
    for (let r = 0; r < size; r += 1) {
      for (let c = 0; c < size; c += 1) {
        if (isDark(r, c)) darkCount += 1;
      }
    }
    const pct = Math.abs((darkCount * 100) / (size * size) - 50);
    score += Math.floor(pct / 5) * 10;
    return score;
  };

  let bestGrid = null;
  let bestScore = Infinity;
  for (let m = 0; m < 8; m += 1) {
    const candidate = grid.map((row) => Int8Array.from(row));
    for (let r = 0; r < size; r += 1) {
      for (let c = 0; c < size; c += 1) {
        if (!isFunc[r][c] && maskFn[m](r, c)) {
          candidate[r][c] = candidate[r][c] === 2 ? 1 : 2;
        }
      }
    }
    writeFormat(candidate, m);
    const sc = penalty(candidate);
    if (sc < bestScore) {
      bestScore = sc;
      bestGrid = candidate;
    }
  }

  return bestGrid.map((row) => Array.from(row, (v) => v === 2));
}

export function generateQrMatrix(text) {
  const bytes = Buffer.from(String(text), 'utf-8');
  const version = chooseVersion(bytes.length);
  const codewords = encodeCodewords(bytes, version);
  return buildMatrix(version, codewords);
}

export function generateQrSvg(text, { sizePx = 220, margin = 3 } = {}) {
  const matrix = generateQrMatrix(text);
  const n = matrix.length;
  const total = n + margin * 2;
  const rects = [];
  for (let r = 0; r < n; r += 1) {
    for (let c = 0; c < n; c += 1) {
      if (matrix[r][c]) {
        rects.push(`M${c + margin},${r + margin}h1v1h-1z`);
      }
    }
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${total} ${total}" width="${sizePx}" height="${sizePx}" shape-rendering="crispEdges"><rect width="${total}" height="${total}" fill="#ffffff"/><path d="${rects.join('')}" fill="#0f172a"/></svg>`;
}
