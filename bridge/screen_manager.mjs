import { spawn } from 'node:child_process';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCRIPT_PATH = path.join(__dirname, 'screen_stream.py');

export function resolvePythonCommand({
  bridgeDir = __dirname,
  platform = process.platform,
  env = process.env,
} = {}) {
  if (env.ANTIGRAVITY_REMOTE_PYTHON && env.ANTIGRAVITY_REMOTE_PYTHON.trim()) {
    return env.ANTIGRAVITY_REMOTE_PYTHON.trim();
  }
  const venvCandidate = platform === 'win32'
    ? path.join(bridgeDir, '.venv', 'Scripts', 'python.exe')
    : path.join(bridgeDir, '.venv', 'bin', 'python');
  if (fs.existsSync(venvCandidate)) {
    return venvCandidate;
  }
  return platform === 'win32' ? 'python' : 'python3';
}

export class ScreenStreamManager extends EventEmitter {
  #proc = null;
  #subscribers = new Set();
  #buffer = Buffer.alloc(0);
  #lastFrame = null;
  #config = { fps: 4, width: 960, quality: 65, target: 'antigravity' };
  #enabled = true;

  get isStreaming() {
    return Boolean(this.#proc && this.#subscribers.size > 0);
  }

  get currentConfig() {
    return { ...this.#config };
  }

  get lastFrame() {
    return this.#lastFrame;
  }

  setEnabled(enabled) {
    this.#enabled = Boolean(enabled);
    if (!this.#enabled) {
      this.#stopProcess();
    } else if (this.#subscribers.size > 0) {
      this.#ensureProcess();
    }
  }

  addSubscriber(client) {
    this.#subscribers.add(client);
    if (this.#enabled) {
      this.#ensureProcess();
      this.sendControl({ force: true });
    }
  }

  removeSubscriber(client) {
    this.#subscribers.delete(client);
    if (this.#subscribers.size === 0) {
      this.#stopProcess();
    }
  }

  updateConfig(partial) {
    if (partial.fps !== undefined) this.#config.fps = Math.max(0.5, Math.min(12, Number(partial.fps) || 4));
    if (partial.width !== undefined) this.#config.width = Math.max(360, Math.min(1920, Number(partial.width) || 960));
    if (partial.quality !== undefined) this.#config.quality = Math.max(30, Math.min(92, Number(partial.quality) || 65));
    if (partial.target === 'antigravity' || partial.target === 'desktop') this.#config.target = partial.target;
    this.sendControl({ ...this.#config, force: true });
    return this.currentConfig;
  }

  sendControl(cmd) {
    if (!this.#proc || !this.#proc.stdin || this.#proc.stdin.destroyed) return;
    try {
      this.#proc.stdin.write(`${JSON.stringify(cmd)}\n`);
    } catch {
      // Ignore write failures during shutdown
    }
  }

  #ensureProcess() {
    if (this.#proc || !this.#enabled) return;
    this.#buffer = Buffer.alloc(0);
    const pythonCmd = resolvePythonCommand();
    const proc = spawn(pythonCmd, ['-u', SCRIPT_PATH], {
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });
    this.#proc = proc;
    this.sendControl({ ...this.#config, force: true });

    proc.stdout.on('data', (chunk) => this.#onStdout(chunk));
    proc.stderr.on('data', (chunk) => {
      const msg = chunk.toString('utf-8').trim();
      if (msg) this.emit('log', msg);
    });
    proc.on('exit', () => {
      if (this.#proc === proc) {
        this.#proc = null;
      }
      if (this.#enabled && this.#subscribers.size > 0) {
        setTimeout(() => this.#ensureProcess(), 1200);
      }
    });
  }

  #onStdout(chunk) {
    this.#buffer = Buffer.concat([this.#buffer, chunk]);
    while (this.#buffer.length >= 8) {
      const metaLen = this.#buffer.readUInt32BE(0);
      const jpegLen = this.#buffer.readUInt32BE(4);
      if (metaLen > 65536 || jpegLen > 20 * 1024 * 1024) {
        this.#buffer = Buffer.alloc(0);
        return;
      }
      const total = 8 + metaLen + jpegLen;
      if (this.#buffer.length < total) return;

      const metaBuf = this.#buffer.subarray(8, 8 + metaLen);
      const jpegBuf = Buffer.from(this.#buffer.subarray(8 + metaLen, total));
      this.#buffer = this.#buffer.subarray(total);

      let meta = {};
      try {
        meta = JSON.parse(metaBuf.toString('utf-8'));
      } catch {
        continue;
      }
      if (meta.error) {
        this.emit('error_frame', meta);
        continue;
      }
      this.#lastFrame = { meta, jpeg: jpegBuf };
      // Binary frame layout for WebSocket:
      // [1 byte magic 0x53 'S'][2 bytes uint16BE metaLen][meta JSON][jpeg bytes]
      const packet = Buffer.alloc(3 + metaBuf.length + jpegBuf.length);
      packet[0] = 0x53;
      packet.writeUInt16BE(metaBuf.length, 1);
      metaBuf.copy(packet, 3);
      jpegBuf.copy(packet, 3 + metaBuf.length);

      for (const client of this.#subscribers) {
        if (!client.isOpen) {
          this.#subscribers.delete(client);
          continue;
        }
        client.sendBinary(packet);
      }
    }
  }

  #stopProcess() {
    if (!this.#proc) return;
    const proc = this.#proc;
    this.#proc = null;
    try {
      proc.stdin.write('{"stop":true}\n');
      proc.stdin.end();
    } catch {
      // Ignore
    }
    setTimeout(() => {
      try {
        proc.kill();
      } catch {
        // Ignore
      }
    }, 300);
  }

  stop() {
    this.#subscribers.clear();
    this.#stopProcess();
  }
}
