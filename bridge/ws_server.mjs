import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

function encodeFrame(opcode, payloadBuffer) {
  const payload = Buffer.isBuffer(payloadBuffer) ? payloadBuffer : Buffer.from(payloadBuffer);
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.alloc(2);
    header[0] = 0x80 | opcode;
    header[1] = len;
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | opcode;
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | opcode;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, payload]);
}

export class WsClient extends EventEmitter {
  #socket;
  #buffer = Buffer.alloc(0);
  #closed = false;
  #fragOpcode = null;
  #fragChunks = [];
  meta = {};

  constructor(socket, meta = {}) {
    super();
    this.#socket = socket;
    this.meta = meta;
    socket.setNoDelay(true);
    socket.on('data', (chunk) => this.#onData(chunk));
    socket.on('close', () => this.#handleClose());
    socket.on('error', () => this.#handleClose());
  }

  get isOpen() {
    return !this.#closed && !this.#socket.destroyed;
  }

  sendJson(obj) {
    this.sendText(JSON.stringify(obj));
  }

  sendText(str) {
    if (!this.isOpen) return;
    try {
      this.#socket.write(encodeFrame(0x1, Buffer.from(str, 'utf-8')));
    } catch {
      this.#handleClose();
    }
  }

  sendBinary(buffer) {
    if (!this.isOpen) return false;
    // Drop stale video/binary frames when the TCP send buffer is backed up
    if (this.#socket.writableLength > 512 * 1024) {
      return false;
    }
    try {
      this.#socket.write(encodeFrame(0x2, buffer));
      return true;
    } catch {
      this.#handleClose();
      return false;
    }
  }

  ping() {
    if (!this.isOpen) return;
    try {
      this.#socket.write(encodeFrame(0x9, Buffer.alloc(0)));
    } catch {
      this.#handleClose();
    }
  }

  close(code = 1000, reason = '') {
    if (this.#closed) return;
    this.#closed = true;
    try {
      const reasonBuf = Buffer.from(reason, 'utf-8');
      const payload = Buffer.alloc(2 + reasonBuf.length);
      payload.writeUInt16BE(code, 0);
      reasonBuf.copy(payload, 2);
      this.#socket.end(encodeFrame(0x8, payload));
    } catch {
      this.#socket.destroy();
    }
    this.emit('close');
  }

  #handleClose() {
    if (this.#closed) return;
    this.#closed = true;
    this.emit('close');
  }

  #onData(chunk) {
    this.#buffer = Buffer.concat([this.#buffer, chunk]);
    while (this.#buffer.length >= 2) {
      const b0 = this.#buffer[0];
      const b1 = this.#buffer[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if (payloadLen === 126) {
        if (this.#buffer.length < offset + 2) return;
        payloadLen = this.#buffer.readUInt16BE(offset);
        offset += 2;
      } else if (payloadLen === 127) {
        if (this.#buffer.length < offset + 8) return;
        payloadLen = Number(this.#buffer.readBigUInt64BE(offset));
        offset += 8;
      }

      if (payloadLen > 16 * 1024 * 1024) {
        this.close(1009, 'Frame too large');
        return;
      }

      const maskLen = masked ? 4 : 0;
      if (this.#buffer.length < offset + maskLen + payloadLen) return;

      let maskKey = null;
      if (masked) {
        maskKey = this.#buffer.subarray(offset, offset + 4);
        offset += 4;
      }

      const payload = Buffer.from(this.#buffer.subarray(offset, offset + payloadLen));
      this.#buffer = this.#buffer.subarray(offset + payloadLen);

      if (masked && maskKey) {
        for (let i = 0; i < payload.length; i += 1) {
          payload[i] ^= maskKey[i % 4];
        }
      }

      this.#dispatchFrame(fin, opcode, payload);
    }
  }

  #dispatchFrame(fin, opcode, payload) {
    if (opcode === 0x8) {
      this.close(1000, 'Client closed');
      return;
    }
    if (opcode === 0x9) {
      if (this.isOpen) this.#socket.write(encodeFrame(0xa, payload));
      return;
    }
    if (opcode === 0xa) {
      this.emit('pong');
      return;
    }

    if (opcode === 0x0) {
      if (this.#fragOpcode === null) return;
      this.#fragChunks.push(payload);
      if (fin) {
        const full = Buffer.concat(this.#fragChunks);
        const orig = this.#fragOpcode;
        this.#fragOpcode = null;
        this.#fragChunks = [];
        this.#emitMessage(orig, full);
      }
      return;
    }

    if (!fin) {
      this.#fragOpcode = opcode;
      this.#fragChunks = [payload];
      return;
    }
    this.#emitMessage(opcode, payload);
  }

  #emitMessage(opcode, buffer) {
    if (opcode === 0x1) {
      const text = buffer.toString('utf-8');
      this.emit('text', text);
      try {
        const json = JSON.parse(text);
        this.emit('json', json);
      } catch {
        // Non-JSON text message
      }
    } else if (opcode === 0x2) {
      this.emit('binary', buffer);
    }
  }
}

export function acceptWebSocketUpgrade(req, socket, head, meta = {}) {
  const key = req.headers['sec-websocket-key'];
  if (!key) {
    socket.write('HTTP/1.1 400 Bad Request\r\n\r\n');
    socket.destroy();
    return null;
  }
  const accept = crypto.createHash('sha1').update(`${key}${WS_GUID}`).digest('base64');
  const headers = [
    'HTTP/1.1 101 Switching Protocols',
    'Upgrade: websocket',
    'Connection: Upgrade',
    `Sec-WebSocket-Accept: ${accept}`,
    '\r\n',
  ];
  socket.write(headers.join('\r\n'));
  const client = new WsClient(socket, meta);
  if (head && head.length > 0) {
    socket.emit('data', head);
  }
  return client;
}
