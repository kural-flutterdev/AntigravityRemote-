import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { AVAILABLE_MODELS, expandSlashCommand, normalizeModelId } from '../antigravity_client.mjs';
import { ConfigStore } from '../config.mjs';
import { generateQrMatrix, generateQrSvg } from '../qr_svg.mjs';
import { resolvePythonCommand } from '../screen_manager.mjs';
import { createBridgeRuntime } from '../server.mjs';
import { TranscriptStore, extractUserRequestText, parseTranscriptLines } from '../transcript_watcher.mjs';
import { WsClient } from '../ws_server.mjs';

test('extractUserRequestText strips wrapper tags cleanly', () => {
  const raw = '<USER_REQUEST>\nBuild a Flutter app\n</USER_REQUEST>\n<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>';
  assert.equal(extractUserRequestText(raw), 'Build a Flutter app');
});

test('parseTranscriptLines pairs tool calls with GENERIC outputs and thoughts', () => {
  const convId = '11111111-2222-3333-4444-555555555555';
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-remote-test-'));
  const logDir = path.join(tmpRoot, 'brain', convId, '.system_generated', 'logs');
  fs.mkdirSync(logDir, { recursive: true });
  const lines = [
    JSON.stringify({ step_index: 0, source: 'USER_EXPLICIT', type: 'USER_INPUT', status: 'DONE', content: '<USER_REQUEST>\nCheck status\n</USER_REQUEST>' }),
    JSON.stringify({ step_index: 1, source: 'MODEL', type: 'PLANNER_RESPONSE', status: 'DONE', model: 'gemini-4', thinking: 'Inspecting repo', tool_calls: [{ name: 'run_command', args: { CommandLine: 'git status' } }] }),
    JSON.stringify({ step_index: 2, source: 'MODEL', type: 'GENERIC', status: 'DONE', content: 'On branch main' }),
    JSON.stringify({ step_index: 3, source: 'MODEL', type: 'PLANNER_RESPONSE', status: 'DONE', model: 'gemini-4', content: 'Repo is clean.', input_tokens: 100, output_tokens: 20 }),
  ].join('\n');
  fs.writeFileSync(path.join(logDir, 'transcript.jsonl'), lines, 'utf-8');

  const store = new TranscriptStore(tmpRoot);
  const parsed = store.readTimeline(convId);
  assert.equal(parsed.exists, true);
  assert.equal(parsed.timeline.length, 4);
  assert.equal(parsed.timeline[0].kind, 'user');
  assert.equal(parsed.timeline[0].text, 'Check status');
  assert.equal(parsed.timeline[1].kind, 'thought');
  assert.equal(parsed.timeline[2].kind, 'tool');
  assert.equal(parsed.timeline[2].output, 'On branch main');
  assert.equal(parsed.timeline[3].kind, 'assistant');
  assert.equal(parsed.timeline[3].text, 'Repo is clean.');
  assert.equal(parsed.latestUsage.inputTokens, 100);
  fs.rmSync(tmpRoot, { recursive: true, force: true });
});

test('generateQrMatrix creates valid finder patterns and SVG', () => {
  const payload = JSON.stringify({ service: 'antigravity-remote', hosts: ['192.168.1.50'], port: 8787, pin: '123456' });
  const matrix = generateQrMatrix(payload);
  const n = matrix.length;
  assert.ok(n >= 21);
  // Top-left finder corners must be dark
  assert.equal(matrix[0][0], true);
  assert.equal(matrix[0][6], true);
  assert.equal(matrix[6][0], true);
  assert.equal(matrix[3][3], true);
  assert.equal(matrix[1][1], false);
  // Dark module at (size - 8, 8)
  assert.equal(matrix[n - 8][8], true);

  const svg = generateQrSvg(payload);
  assert.ok(svg.startsWith('<svg '));
  assert.ok(svg.includes('<path '));
});

// Independent ISO/IEC 18004 QR matrix & SVG decoder for round-trip verification
function decodeQrSvgStrict(svg) {
  const vbMatch = svg.match(/viewBox="0 0 (\d+) (\d+)"/);
  assert.ok(vbMatch, 'SVG missing viewBox');
  const total = Number(vbMatch[1]);
  assert.equal(total, Number(vbMatch[2]));
  const pathMatch = svg.match(/<path d="([^"]*)"/);
  assert.ok(pathMatch, 'SVG missing path');

  const full = Array.from({ length: total }, () => new Uint8Array(total));
  for (const m of pathMatch[1].matchAll(/M(\d+),(\d+)h(\d+)v1h-\d+z/g)) {
    const x0 = Number(m[1]);
    const y0 = Number(m[2]);
    const w = Number(m[3]);
    for (let dx = 0; dx < w; dx += 1) {
      full[y0][x0 + dx] = 1;
    }
  }

  // Detect quiet-zone margin from first dark module of top-left finder
  let margin = -1;
  for (let i = 0; i < total; i += 1) {
    if (full[i][i] === 1) {
      margin = i;
      break;
    }
  }
  assert.ok(margin >= 1, `Invalid quiet zone margin: ${margin}`);
  for (let r = 0; r < total; r += 1) {
    for (let c = 0; c < total; c += 1) {
      if (r < margin || r >= total - margin || c < margin || c >= total - margin) {
        assert.equal(full[r][c], 0, `Quiet zone polluted at (${r}, ${c})`);
      }
    }
  }

  const size = total - margin * 2;
  assert.equal((size - 17) % 4, 0, `Invalid QR module size ${size}`);
  const version = (size - 17) / 4;
  const mat = Array.from({ length: size }, (_, r) =>
    Array.from({ length: size }, (_, c) => full[r + margin][c + margin] === 1)
  );

  // Verify dark module
  assert.equal(mat[size - 8][8], true, 'Missing dark module');

  // Verify timing patterns
  for (let i = 8; i < size - 8; i += 1) {
    assert.equal(mat[6][i], i % 2 === 0, `Timing row 6 mismatch at ${i}`);
    assert.equal(mat[i][6], i % 2 === 0, `Timing col 6 mismatch at ${i}`);
  }

  // Read Format Info Copy 1: (8,0..5),(8,7),(8,8),(7,8),(5..0,8) MSB->LSB
  let fmt1 = 0;
  for (let c = 0; c <= 5; c += 1) fmt1 = (fmt1 << 1) | (mat[8][c] ? 1 : 0);
  fmt1 = (fmt1 << 1) | (mat[8][7] ? 1 : 0);
  fmt1 = (fmt1 << 1) | (mat[8][8] ? 1 : 0);
  fmt1 = (fmt1 << 1) | (mat[7][8] ? 1 : 0);
  for (let r = 5; r >= 0; r -= 1) fmt1 = (fmt1 << 1) | (mat[r][8] ? 1 : 0);

  // Read Format Info Copy 2: (size-1..size-7,8),(8,size-8..size-1) MSB->LSB
  let fmt2 = 0;
  for (let r = size - 1; r >= size - 7; r -= 1) fmt2 = (fmt2 << 1) | (mat[r][8] ? 1 : 0);
  for (let c = size - 8; c < size; c += 1) fmt2 = (fmt2 << 1) | (mat[8][c] ? 1 : 0);

  assert.equal(fmt1, fmt2, `Format info mismatch: 0x${fmt1.toString(16)} vs 0x${fmt2.toString(16)}`);

  // Verify BCH(15,5) syndrome == 0 after unmasking with 0x5412
  const unmaskedFmt = fmt1 ^ 0x5412;
  let rem = unmaskedFmt;
  for (let i = 14; i >= 10; i -= 1) {
    if ((rem >> i) & 1) rem ^= 0x537 << (i - 10);
  }
  assert.equal(rem, 0, `Format BCH syndrome non-zero: ${rem}`);
  const ecBits = (unmaskedFmt >> 13) & 0x3;
  const maskIdx = (unmaskedFmt >> 10) & 0x7;
  assert.equal(ecBits, 0b01, 'Expected EC Level L (01)');

  // For v >= 7, verify both Version Info copies and Golay(18,6) syndrome == 0
  if (version >= 7) {
    let ver1 = 0;
    for (let r = 5; r >= 0; r -= 1) {
      for (let c = size - 9; c >= size - 11; c -= 1) {
        ver1 = (ver1 << 1) | (mat[r][c] ? 1 : 0);
      }
    }
    let ver2 = 0;
    for (let c = 5; c >= 0; c -= 1) {
      for (let r = size - 9; r >= size - 11; r -= 1) {
        ver2 = (ver2 << 1) | (mat[r][c] ? 1 : 0);
      }
    }
    assert.equal(ver1, ver2, 'Version info copies differ');
    let vrem = ver1;
    for (let i = 17; i >= 12; i -= 1) {
      if ((vrem >> i) & 1) vrem ^= 0x1f25 << (i - 12);
    }
    assert.equal(vrem, 0, 'Version Golay syndrome non-zero');
    assert.equal(ver1 >> 12, version, 'Decoded QR version mismatch');
  }

  // Mark function modules independently from ISO 18004 coordinates
  const alignTable = {
    1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34],
    7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50],
    11: [6, 30, 54], 12: [6, 32, 58], 13: [6, 34, 62], 14: [6, 26, 46, 66],
    15: [6, 26, 48, 70], 16: [6, 26, 50, 74], 17: [6, 30, 54, 78],
    18: [6, 30, 56, 82], 19: [6, 30, 58, 86], 20: [6, 34, 62, 90],
  };
  const isFunc = Array.from({ length: size }, () => new Uint8Array(size));
  const markRect = (r0, c0, h, w) => {
    for (let r = Math.max(0, r0); r < Math.min(size, r0 + h); r += 1) {
      for (let c = Math.max(0, c0); c < Math.min(size, c0 + w); c += 1) {
        isFunc[r][c] = 1;
      }
    }
  };
  markRect(0, 0, 9, 9);
  markRect(0, size - 8, 9, 8);
  markRect(size - 8, 0, 8, 9);
  for (let i = 8; i < size - 8; i += 1) {
    isFunc[6][i] = 1;
    isFunc[i][6] = 1;
  }
  for (const r0 of alignTable[version]) {
    for (const c0 of alignTable[version]) {
      if ((r0 === 6 && c0 === 6) || (r0 === 6 && c0 === size - 7) || (r0 === size - 7 && c0 === 6)) continue;
      markRect(r0 - 2, c0 - 2, 5, 5);
    }
  }
  if (version >= 7) {
    markRect(0, size - 11, 6, 3);
    markRect(size - 11, 0, 3, 6);
  }

  const maskFns = [
    (r, c) => (r + c) % 2 === 0,
    (r) => r % 2 === 0,
    (_, c) => c % 3 === 0,
    (r, c) => (r + c) % 3 === 0,
    (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0,
    (r, c) => ((r * c) % 2) + ((r * c) % 3) === 0,
    (r, c) => (((r * c) % 2) + ((r * c) % 3)) % 2 === 0,
    (r, c) => (((r + c) % 2) + ((r * c) % 3)) % 2 === 0,
  ];

  const bits = [];
  let upward = true;
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right -= 1;
    for (let vert = 0; vert < size; vert += 1) {
      const r = upward ? size - 1 - vert : vert;
      for (let lr = 0; lr < 2; lr += 1) {
        const c = right - lr;
        if (!isFunc[r][c]) {
          const bit = mat[r][c] !== maskFns[maskIdx](r, c);
          bits.push(bit ? 1 : 0);
        }
      }
    }
    upward = !upward;
  }

  const codewords = [];
  for (let i = 0; i + 7 < bits.length; i += 8) {
    let b = 0;
    for (let j = 0; j < 8; j += 1) b = (b << 1) | bits[i + j];
    codewords.push(b);
  }

  const specs = {
    1: [19, 7, 1, 19, 0, 0], 2: [34, 10, 1, 34, 0, 0], 3: [55, 15, 1, 55, 0, 0],
    4: [80, 20, 1, 80, 0, 0], 5: [108, 26, 1, 108, 0, 0], 6: [136, 18, 2, 68, 0, 0],
    7: [156, 20, 2, 78, 0, 0], 8: [194, 24, 2, 97, 0, 0], 9: [232, 30, 2, 116, 0, 0],
    10: [274, 18, 2, 68, 2, 69], 11: [324, 20, 4, 81, 0, 0], 12: [370, 24, 2, 92, 2, 93],
    13: [428, 26, 4, 107, 0, 0], 14: [461, 30, 3, 115, 1, 116], 15: [523, 22, 5, 87, 1, 88],
    16: [589, 24, 5, 98, 1, 99], 17: [647, 28, 1, 107, 5, 108], 18: [721, 30, 5, 120, 1, 121],
    19: [795, 28, 3, 113, 4, 114], 20: [861, 28, 3, 107, 5, 108],
  };
  const [totalData, ecLen, b1, d1, b2, d2] = specs[version];
  const blockCount = b1 + b2;
  assert.equal(codewords.length, totalData + blockCount * ecLen);

  // De-interleave data and EC blocks
  const blocks = [
    ...Array.from({ length: b1 }, () => new Array(d1 + ecLen)),
    ...Array.from({ length: b2 }, () => new Array(d2 + ecLen)),
  ];
  let idx = 0;
  const maxD = Math.max(d1, d2);
  for (let i = 0; i < maxD; i += 1) {
    for (let b = 0; b < blockCount; b += 1) {
      const dLen = b < b1 ? d1 : d2;
      if (i < dLen) blocks[b][i] = codewords[idx++];
    }
  }
  for (let i = 0; i < ecLen; i += 1) {
    for (let b = 0; b < blockCount; b += 1) {
      const dLen = b < b1 ? d1 : d2;
      blocks[b][dLen + i] = codewords[idx++];
    }
  }

  // Verify Reed-Solomon syndromes in GF(2^8) for every block
  const exp = new Uint8Array(512);
  const log = new Uint8Array(256);
  let x = 1;
  for (let i = 0; i < 255; i += 1) {
    exp[i] = x;
    log[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i += 1) exp[i] = exp[i - 255];
  const gfMul = (a, b) => (a === 0 || b === 0 ? 0 : exp[log[a] + log[b]]);

  for (let b = 0; b < blockCount; b += 1) {
    const blk = blocks[b];
    for (let s = 0; s < ecLen; s += 1) {
      let acc = 0;
      const root = exp[s];
      for (const cw of blk) acc = gfMul(acc, root) ^ cw;
      assert.equal(acc, 0, `RS syndrome S_${s} non-zero in block ${b}`);
    }
  }

  // Decode Byte-mode payload
  const dataBits = [];
  for (let b = 0; b < blockCount; b += 1) {
    const dLen = b < b1 ? d1 : d2;
    for (let i = 0; i < dLen; i += 1) {
      for (let k = 7; k >= 0; k -= 1) dataBits.push((blocks[b][i] >> k) & 1);
    }
  }
  const readBits = (pos, len) => {
    let v = 0;
    for (let i = 0; i < len; i += 1) v = (v << 1) | dataBits[pos + i];
    return v;
  };
  assert.equal(readBits(0, 4), 0b0100, 'Expected byte mode');
  const countBits = version <= 9 ? 8 : 16;
  const byteLen = readBits(4, countBits);
  const out = [];
  let p = 4 + countBits;
  for (let i = 0; i < byteLen; i += 1) {
    out.push(readBits(p, 8));
    p += 8;
  }
  return Buffer.from(out).toString('utf-8');
}

test('QR SVG round-trip decodes cleanly across versions 1..20 with valid BCH, Golay, and RS syndromes', () => {
  const samples = [
    'hi',
    'http://192.168.1.50:8787',
    JSON.stringify({
      service: 'antigravity-remote',
      version: 1,
      name: 'DESKTOP-TEST',
      hosts: ['192.168.31.225'],
      port: 8787,
      pin: '674713',
      pairingSecret: 'e5676666eb34d7c048f28cdac490e84a',
    }),
    JSON.stringify({
      service: 'antigravity-remote',
      version: 1,
      name: 'LONG-WORKSTATION-NAME',
      hosts: ['192.168.31.225', '10.0.0.42', '172.16.0.10', '192.168.56.1'],
      port: 8787,
      pin: '998877',
      pairingSecret: '0123456789abcdef0123456789abcdef',
    }),
    'A'.repeat(420),
    'B'.repeat(750),
  ];

  for (const text of samples) {
    const svg = generateQrSvg(text, { sizePx: 240, margin: 4 });
    const decoded = decodeQrSvgStrict(svg);
    assert.equal(decoded, text);
  }
});

test('AVAILABLE_MODELS excludes legacy aliases and ConfigStore migrates legacy defaultModel', () => {
  const ids = AVAILABLE_MODELS.map((m) => m.id);
  assert.ok(!ids.includes('flash'));
  assert.ok(!ids.includes('pro'));
  assert.ok(!ids.includes('flash_lite'));
  assert.ok(ids.includes('gemini-4-hydrogen-xhigh'));
  assert.equal(normalizeModelId('flash'), 'gemini-4-hydrogen-xhigh');
  assert.equal(normalizeModelId('pro'), 'gemini-4-neon-high');

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-cfg-test-'));
  try {
    fs.writeFileSync(
      path.join(tmpDir, 'bridge-config.json'),
      JSON.stringify({ port: 8787, defaultModel: 'flash', devices: [] }),
      'utf-8'
    );
    const cfg = new ConfigStore(tmpDir);
    assert.equal(cfg.defaultModel, 'gemini-4-hydrogen-xhigh');
    const persisted = JSON.parse(fs.readFileSync(path.join(tmpDir, 'bridge-config.json'), 'utf-8'));
    assert.equal(persisted.defaultModel, 'gemini-4-hydrogen-xhigh');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('Bridge HTTP + WebSocket pairing, auth, and command dispatch flow', async () => {
  const tmpApp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-bridge-test-'));
  const convId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
  const logDir = path.join(tmpApp, 'brain', convId, '.system_generated', 'logs');
  fs.mkdirSync(logDir, { recursive: true });
  fs.writeFileSync(
    path.join(logDir, 'transcript.jsonl'),
    JSON.stringify({ step_index: 0, source: 'USER_EXPLICIT', type: 'USER_INPUT', status: 'DONE', content: '<USER_REQUEST>\nInitial test\n</USER_REQUEST>' }) + '\n',
    'utf-8'
  );

  const sentCalls = [];
  const fakeAntigravity = {
    isConnected: true,
    isSidecarEnvironment: true,
    statusSummary: { connected: true, sidecarMode: true, hasAgentApiExe: true },
    async listConversations() {
      return {
        conversations: [
          {
            id: convId,
            annotations: { title: 'Test Session' },
            state: { summary: 'Initial test', runState: 'RUN_STATE_IDLE', updateTime: new Date().toISOString() },
            metadata: { createTime: new Date().toISOString(), projectId: 'outside-of-project' },
          },
        ],
      };
    },
    async getConversation() {
      return { id: convId, state: { runState: 'RUN_STATE_IDLE' } };
    },
    async createConversation({ prompt, model }) {
      sentCalls.push({ kind: 'new', prompt, model });
      return { conversation: { id: '99999999-8888-7777-6666-555555555555', annotations: { title: 'Created' }, state: { runState: 'RUN_STATE_RUNNING' } } };
    },
    async sendMessageToConversation(id, message, opts) {
      sentCalls.push({ kind: 'continue', id, message, opts });
      return { ok: true };
    },
    listProjects() {
      return [{ id: 'proj-1', name: 'TestProj', path: tmpApp, exists: true, source: 'test' }];
    },
    getQueueFor() {
      return [];
    },
    async processQueueIfIdle() {
      return null;
    },
  };

  // Isolate ConfigStore in temp dir by monkeypatching not needed if we pass a light subclass or custom state:
  const config = new ConfigStore(path.join(tmpApp, 'bridge-data'));
  const runtime = await createBridgeRuntime({
    port: 0,
    host: '127.0.0.1',
    disableDiscovery: true,
    disableSidecar: true,
    disableSetupChecks: true,
    webAppDir: null,
    pollIntervalMs: 250,
    appDataDir: tmpApp,
    antigravity: fakeAntigravity,
    config,
  });

  const { port } = await runtime.start();
  const baseUrl = `http://127.0.0.1:${port}`;
  let pairedDeviceId = null;

  try {
    // 1. Health check works without auth
    const health = await fetch(`${baseUrl}/api/health`).then((r) => r.json());
    assert.equal(health.ok, true);
    assert.equal(health.sidecarConnected, true);

    // 2. Unauthenticated bootstrap rejected with 401
    const unauth = await fetch(`${baseUrl}/api/bootstrap`);
    assert.equal(unauth.status, 401);

    // 3. Invalid PIN rejected
    const badPair = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pin: '000000', deviceName: 'BadPhone' }),
    });
    assert.equal(badPair.status, 401);

    // 4. Valid PIN returns bearer token
    const pairRes = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pin: config.pairingPin, deviceName: 'Pixel Test', platform: 'android' }),
    });
    assert.equal(pairRes.status, 200);
    const pairData = await pairRes.json();
    assert.ok(pairData.token);
    pairedDeviceId = pairData.device.id;

    // 4b. Loopback admin state QR SVG decodes back to valid QR payload and pairs via pairingSecret
    const adminState = await fetch(`${baseUrl}/_admin/state`).then((r) => r.json());
    const decodedQr = JSON.parse(decodeQrSvgStrict(adminState.pairing.qrSvg));
    assert.equal(decodedQr.service, 'antigravity-remote');
    assert.equal(decodedQr.pin, config.pairingPin);
    assert.equal(decodedQr.pairingSecret, config.pairingSecret);

    const qrPairRes = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        pairingSecret: decodedQr.pairingSecret,
        deviceName: 'QR Phone Test',
        platform: 'android',
      }),
    });
    assert.equal(qrPairRes.status, 200);
    const qrPairData = await qrPairRes.json();
    assert.ok(qrPairData.token);
    config.revokeDevice(qrPairData.device.id);

    // 5. Authenticated bootstrap returns conversations & current models only
    const boot = await fetch(`${baseUrl}/api/bootstrap`, {
      headers: { Authorization: `Bearer ${pairData.token}` },
    }).then((r) => r.json());
    assert.equal(boot.conversations.length, 1);
    assert.equal(boot.conversations[0].id, convId);
    const bootModelIds = boot.models.map((m) => m.id);
    assert.ok(!bootModelIds.includes('flash') && !bootModelIds.includes('pro') && !bootModelIds.includes('flash_lite'));

    // 6. WebSocket connects, receives transcript, and dispatches live command
    const wsMessages = [];
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${encodeURIComponent(pairData.token)}`);
    await new Promise((resolve, reject) => {
      ws.addEventListener('open', resolve);
      ws.addEventListener('error', reject);
    });
    ws.addEventListener('message', (ev) => {
      wsMessages.push(JSON.parse(ev.data));
    });

    ws.send(JSON.stringify({ type: 'watch_conversation', conversationId: convId }));
    ws.send(JSON.stringify({
      type: 'command',
      requestId: 'req-1',
      mode: 'continue',
      conversationId: convId,
      prompt: 'Run flutter test now',
      model: 'gemini-4-hydrogen-xhigh',
    }));

    await new Promise((r) => setTimeout(r, 250));
    assert.ok(wsMessages.some((m) => m.type === 'transcript_update' && m.timeline.length === 1));
    assert.ok(wsMessages.some((m) => m.type === 'command_result' && m.requestId === 'req-1' && m.ok === true));
    assert.equal(sentCalls[0].kind, 'continue');
    assert.equal(sentCalls[0].message, 'Run flutter test now');
    assert.equal(sentCalls[0].opts.model, 'gemini-4-hydrogen-xhigh');

    ws.close();
  } finally {
    if (pairedDeviceId) config.revokeDevice(pairedDeviceId);
    await runtime.stop();
    fs.rmSync(tmpApp, { recursive: true, force: true });
  }
});

test('resolvePythonCommand prefers ANTIGRAVITY_REMOTE_PYTHON, then local .venv, then PATH default', () => {
  const tmpBridge = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-venv-test-'));
  try {
    const winPy = path.join(tmpBridge, '.venv', 'Scripts', 'python.exe');
    fs.mkdirSync(path.dirname(winPy), { recursive: true });
    fs.writeFileSync(winPy, '', 'utf-8');

    assert.equal(
      resolvePythonCommand({ bridgeDir: tmpBridge, platform: 'win32', env: { ANTIGRAVITY_REMOTE_PYTHON: 'C:/custom/python.exe' } }),
      'C:/custom/python.exe'
    );
    assert.equal(
      resolvePythonCommand({ bridgeDir: tmpBridge, platform: 'win32', env: {} }),
      winPy
    );
    assert.equal(
      resolvePythonCommand({ bridgeDir: path.join(tmpBridge, 'missing'), platform: 'linux', env: {} }),
      'python3'
    );
  } finally {
    fs.rmSync(tmpBridge, { recursive: true, force: true });
  }
});

test('Bridge serves /app/ fallback when unbuilt, serves static web app when built, and blocks traversal', async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-web-test-'));
  const webDir = path.join(tmpDir, 'web');
  const fakeAg = {
    isConnected: false,
    isSidecarEnvironment: false,
    statusSummary: { connected: false, sidecarMode: false, hasAgentApiExe: false },
    listProjects() { return []; },
    getQueueFor() { return []; },
    async processQueueIfIdle() { return null; },
  };

  // 1. Unbuilt fallback returns HTML with APK link
  const rtFallback = await createBridgeRuntime({
    port: 0,
    host: '127.0.0.1',
    disableDiscovery: true,
    disableSidecar: true,
    disableSetupChecks: true,
    webAppDir: null,
    appDataDir: tmpDir,
    antigravity: fakeAg,
    config: new ConfigStore(path.join(tmpDir, 'cfg1')),
  });
  const s1 = await rtFallback.start();
  try {
    const redir = await fetch(`http://127.0.0.1:${s1.port}/app`, { redirect: 'manual' });
    assert.equal(redir.status, 302);
    assert.equal(redir.headers.get('location'), '/app/');

    const fallbackHtml = await fetch(`http://127.0.0.1:${s1.port}/app/`).then((r) => r.text());
    assert.ok(fallbackHtml.includes('Download Android APK'));

    const state = await fetch(`http://127.0.0.1:${s1.port}/_admin/state`).then((r) => r.json());
    assert.equal(state.appLinks.webAppBuilt, false);
    assert.equal(state.setup.webApp.built, false);
    assert.ok(decodeQrSvgStrict(state.appLinks.apkQrSvg).includes('AntigravityRemote.apk'));
    assert.ok(decodeQrSvgStrict(state.appLinks.webAppQrSvg).endsWith('/app/'));
  } finally {
    await rtFallback.stop();
  }

  // 2. Built web app serves index.html, SPA fallback, JS asset, and rejects path traversal
  fs.mkdirSync(webDir, { recursive: true });
  fs.writeFileSync(path.join(webDir, 'index.html'), '<html><body>WEB_OK</body></html>', 'utf-8');
  fs.writeFileSync(path.join(webDir, 'app.js'), 'console.log("ok");', 'utf-8');
  fs.writeFileSync(path.join(tmpDir, 'secret.txt'), 'TOP_SECRET', 'utf-8');

  const rtBuilt = await createBridgeRuntime({
    port: 0,
    host: '127.0.0.1',
    disableDiscovery: true,
    disableSidecar: true,
    disableSetupChecks: true,
    webAppDir: webDir,
    appDataDir: tmpDir,
    antigravity: fakeAg,
    config: new ConfigStore(path.join(tmpDir, 'cfg2')),
  });
  const s2 = await rtBuilt.start();
  try {
    const html = await fetch(`http://127.0.0.1:${s2.port}/app/`).then((r) => r.text());
    assert.ok(html.includes('WEB_OK'));

    const jsRes = await fetch(`http://127.0.0.1:${s2.port}/app/app.js`);
    assert.equal(jsRes.status, 200);
    assert.ok((jsRes.headers.get('content-type') || '').includes('javascript'));

    const spaRes = await fetch(`http://127.0.0.1:${s2.port}/app/sessions/123`);
    assert.equal(spaRes.status, 200);
    assert.ok((await spaRes.text()).includes('WEB_OK'));

    const traversal = await fetch(`http://127.0.0.1:${s2.port}/app/%2e%2e/secret.txt`);
    assert.ok(traversal.status === 403 || traversal.status === 404);
    assert.ok(!(await traversal.text()).includes('TOP_SECRET'));

    // Raw HTTP request with unnormalized %2e%2e/secret.txt exercises server-side path traversal guard
    const rawResp = await fetch(`http://127.0.0.1:${s2.port}/app/sub/..%2f..%2fsecret.txt`);
    assert.ok(rawResp.status === 403 || rawResp.status === 404);
    assert.ok(!(await rawResp.text()).includes('TOP_SECRET'));

    const state = await fetch(`http://127.0.0.1:${s2.port}/_admin/state`).then((r) => r.json());
    assert.equal(state.appLinks.webAppBuilt, true);
    assert.equal(state.setup.webApp.built, true);
  } finally {
    await rtBuilt.stop();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('parseTranscriptLines caps oversized paired tool output and WsClient.sendBinary applies backpressure', () => {
  const huge = 'x'.repeat(25000);
  const lines = [
    JSON.stringify({ step_index: 0, source: 'MODEL', type: 'PLANNER_RESPONSE', status: 'DONE', tool_calls: [{ name: 'run_command', args: {} }] }),
    JSON.stringify({ step_index: 1, source: 'MODEL', type: 'GENERIC', status: 'DONE', content: huge }),
  ].join('\n');
  const parsed = parseTranscriptLines(lines);
  assert.equal(parsed.timeline.length, 1);
  assert.ok(parsed.timeline[0].output.length < 16200);
  assert.ok(parsed.timeline[0].output.includes('[truncated 9000 chars]'));

  const written = [];
  const fakeSocket = {
    destroyed: false,
    writableLength: 600 * 1024,
    setNoDelay() {},
    on() {},
    write(buf) { written.push(buf); },
    end() {},
    destroy() {},
  };
  const wsClient = new WsClient(fakeSocket);
  assert.equal(wsClient.sendBinary(Buffer.from([0x53, 0, 0])), false);
  assert.equal(written.length, 0);
  fakeSocket.writableLength = 0;
  assert.equal(wsClient.sendBinary(Buffer.from([0x53, 0, 0])), true);
  assert.equal(written.length, 1);
});

test('expandSlashCommand expands /plan, /boost, /goal, /swarm and preserves normal prompts', () => {
  assert.equal(expandSlashCommand('Summarize current progress.'), 'Summarize current progress.');
  const planWithTask = expandSlashCommand('/plan Build login flow');
  assert.ok(planWithTask.startsWith('[Mode: Plan]'));
  assert.ok(planWithTask.includes('Task: Build login flow'));

  const bareGoal = expandSlashCommand('  /GOAL  ');
  assert.ok(bareGoal.startsWith('[Mode: Goal'));

  const boostTask = expandSlashCommand('/boost Optimize DB');
  assert.ok(boostTask.startsWith('[Mode: Boost'));
  assert.ok(boostTask.includes('Task: Optimize DB'));

  const swarmTask = expandSlashCommand('/swarm Audit modules');
  assert.ok(swarmTask.startsWith('[Mode: Swarm'));
  assert.ok(swarmTask.includes('Task: Audit modules'));
});

test('Bridge upload endpoint saves image & file, serves them back, blocks traversal, and attaches paths to commands', async () => {
  const tmpApp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-upload-test-'));
  const convId = '11111111-2222-3333-4444-555555555555';
  const sentCalls = [];
  const fakeAntigravity = {
    isConnected: true,
    isSidecarEnvironment: true,
    statusSummary: { connected: true, sidecarMode: true, hasAgentApiExe: true },
    async listConversations() {
      return { conversations: [] };
    },
    async createConversation({ prompt, model }) {
      sentCalls.push({ kind: 'new', prompt, model });
      return {
        conversation: {
          id: convId,
          annotations: { title: 'Upload Task' },
          state: { runState: 'RUN_STATE_RUNNING' },
        },
      };
    },
    async sendMessageToConversation(id, message, opts) {
      sentCalls.push({ kind: 'continue', id, message, opts });
      return { ok: true };
    },
    listProjects() { return []; },
    getQueueFor() { return []; },
    async processQueueIfIdle() { return null; },
  };

  const config = new ConfigStore(path.join(tmpApp, 'bridge-data'));
  const runtime = await createBridgeRuntime({
    port: 0,
    host: '127.0.0.1',
    disableDiscovery: true,
    disableSidecar: true,
    disableSetupChecks: true,
    webAppDir: null,
    appDataDir: tmpApp,
    antigravity: fakeAntigravity,
    config,
  });

  const { port } = await runtime.start();
  const baseUrl = `http://127.0.0.1:${port}`;
  let deviceId = null;

  try {
    const pairData = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pin: config.pairingPin, deviceName: 'Upload Phone', platform: 'android' }),
    }).then((r) => r.json());
    deviceId = pairData.device.id;
    const headers = { Authorization: `Bearer ${pairData.token}` };

    // Unauthenticated upload is rejected
    const unauth = await fetch(`${baseUrl}/api/uploads?name=test.txt`, {
      method: 'POST',
      body: Buffer.from('hello'),
    });
    assert.equal(unauth.status, 401);

    // Upload an image and a text file
    const imgBytes = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    const imgUpload = await fetch(`${baseUrl}/api/uploads?name=screen%20shot.png`, {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'image/png' },
      body: imgBytes,
    }).then((r) => r.json());
    assert.equal(imgUpload.ok, true);
    assert.equal(imgUpload.file.name, 'screen shot.png');
    assert.equal(imgUpload.file.isImage, true);
    assert.equal(imgUpload.file.mimeType, 'image/png');
    assert.ok(fs.existsSync(imgUpload.file.path));

    const txtUpload = await fetch(`${baseUrl}/api/uploads?name=../../notes.txt`, {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'text/plain' },
      body: Buffer.from('debug log line 1'),
    }).then((r) => r.json());
    assert.equal(txtUpload.ok, true);
    assert.equal(txtUpload.file.name, 'notes.txt');
    assert.equal(txtUpload.file.isImage, false);

    // GET /api/uploads/:savedName returns the uploaded bytes
    const fetchedImg = await fetch(`${baseUrl}${imgUpload.file.url}`, { headers });
    assert.equal(fetchedImg.status, 200);
    assert.deepEqual(Buffer.from(await fetchedImg.arrayBuffer()), imgBytes);

    // Traversal on GET /api/uploads is rejected
    const badGet = await fetch(`${baseUrl}/api/uploads/..%2fbridge-config.json`, { headers });
    assert.equal(badGet.status, 400);

    // Send command with attachments and empty prompt (auto-generates prompt + attached paths)
    const cmdRes = await fetch(`${baseUrl}/api/commands`, {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        mode: 'continue',
        conversationId: convId,
        prompt: '',
        attachments: [imgUpload.file, txtUpload.file],
      }),
    });
    assert.equal(cmdRes.status, 200);
    assert.equal(sentCalls.length, 1);
    assert.equal(sentCalls[0].kind, 'continue');
    assert.ok(sentCalls[0].message.includes('Please inspect the attached file(s).'));
    assert.ok(sentCalls[0].message.includes('[Attached from phone]'));
    assert.ok(sentCalls[0].message.includes(imgUpload.file.path));
    assert.ok(sentCalls[0].message.includes(txtUpload.file.path));

    // Reject forged/missing attachment references
    const badCmd = await fetch(`${baseUrl}/api/commands`, {
      method: 'POST',
      headers: { ...headers, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        mode: 'new',
        prompt: 'Inspect',
        attachments: [{ savedName: '../bridge-config.json', name: 'bridge-config.json' }],
      }),
    });
    assert.equal(badCmd.status, 500);
  } finally {
    if (deviceId) config.revokeDevice(deviceId);
    await runtime.stop();
    fs.rmSync(tmpApp, { recursive: true, force: true });
  }
});

test('Revoking a device via HTTP or Sidecar immediately notifies and closes its WebSocket and invalidates its token', async () => {
  const tmpApp = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-revoke-test-'));
  const sidecarRoutes = new Map();
  class FakeSidecarApp {
    page(route, handler) { sidecarRoutes.set(`PAGE:${route}`, handler); }
    api(route, handler, method = 'GET') { sidecarRoutes.set(`${method}:${route}`, handler); }
    async run() {}
    async close() {}
  }

  const fakeAntigravity = {
    isConnected: false,
    isSidecarEnvironment: true,
    statusSummary: { connected: false, sidecarMode: true, hasAgentApiExe: false },
    listProjects() { return []; },
    getQueueFor() { return []; },
    async processQueueIfIdle() { return null; },
  };

  const config = new ConfigStore(path.join(tmpApp, 'bridge-data'));
  const runtime = await createBridgeRuntime({
    port: 0,
    host: '127.0.0.1',
    disableDiscovery: true,
    disableSetupChecks: true,
    sidecarSdk: { SidecarApp: FakeSidecarApp },
    webAppDir: null,
    appDataDir: tmpApp,
    antigravity: fakeAntigravity,
    config,
  });

  const { port, sidecarActive } = await runtime.start();
  assert.equal(sidecarActive, true);
  const baseUrl = `http://127.0.0.1:${port}`;

  try {
    // Pair two phones
    const phoneA = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pin: config.pairingPin, deviceName: 'Phone A', platform: 'android' }),
    }).then((r) => r.json());
    const phoneB = await fetch(`${baseUrl}/api/pair`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ pin: config.pairingPin, deviceName: 'Phone B', platform: 'android' }),
    }).then((r) => r.json());

    const openWs = async (token) => {
      const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?token=${encodeURIComponent(token)}`);
      const messages = [];
      const closed = new Promise((resolve) => {
        ws.addEventListener('close', (ev) => resolve({ code: ev.code, reason: ev.reason }));
      });
      ws.addEventListener('message', (ev) => {
        if (typeof ev.data === 'string') messages.push(JSON.parse(ev.data));
      });
      await new Promise((resolve, reject) => {
        ws.addEventListener('open', resolve);
        ws.addEventListener('error', reject);
      });
      return { ws, messages, closed };
    };

    const connA = await openWs(phoneA.token);
    const connB = await openWs(phoneB.token);

    // 1. Revoke Phone A via HTTP /_admin/revoke
    const httpRevoke = await fetch(`${baseUrl}/_admin/revoke`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ deviceId: phoneA.device.id }),
    }).then((r) => r.json());
    assert.equal(httpRevoke.revoked, true);

    const closeA = await connA.closed;
    assert.equal(closeA.code, 4001);
    assert.ok(connA.messages.some((m) => m.type === 'device_revoked' && m.deviceId === phoneA.device.id));

    const postRevokeA = await fetch(`${baseUrl}/api/bootstrap`, {
      headers: { Authorization: `Bearer ${phoneA.token}` },
    });
    assert.equal(postRevokeA.status, 401);

    // Phone B is still open
    assert.equal(connB.ws.readyState, WebSocket.OPEN);

    // 2. Revoke Phone B via Sidecar /_admin/revoke handler
    const sidecarRevokeHandler = sidecarRoutes.get('POST:/_admin/revoke');
    assert.ok(typeof sidecarRevokeHandler === 'function');
    const sidecarRevoke = await sidecarRevokeHandler({ deviceId: phoneB.device.id });
    assert.equal(sidecarRevoke.revoked, true);

    const closeB = await connB.closed;
    assert.equal(closeB.code, 4001);
    assert.ok(connB.messages.some((m) => m.type === 'device_revoked' && m.deviceId === phoneB.device.id));

    const postRevokeB = await fetch(`${baseUrl}/api/bootstrap`, {
      headers: { Authorization: `Bearer ${phoneB.token}` },
    });
    assert.equal(postRevokeB.status, 401);
  } finally {
    await runtime.stop();
    fs.rmSync(tmpApp, { recursive: true, force: true });
  }
});
