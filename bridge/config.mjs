import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const BRIDGE_ROOT = __dirname;
export const DATA_DIR = path.join(BRIDGE_ROOT, 'data');
export const CONFIG_PATH = path.join(DATA_DIR, 'bridge-config.json');
export const AUDIT_LOG_PATH = path.join(DATA_DIR, 'command-audit.jsonl');

const DEFAULT_PORT = 8787;
const DEFAULT_DISCOVERY_PORT = 8788;
const DEFAULT_MODEL_ID = 'gemini-4-hydrogen-xhigh';
const LEGACY_MODEL_ALIASES = new Set(['flash', 'pro', 'flash_lite']);

function normalizeDefaultModel(modelId) {
  const clean = typeof modelId === 'string' ? modelId.trim() : '';
  if (!clean || LEGACY_MODEL_ALIASES.has(clean)) {
    return DEFAULT_MODEL_ID;
  }
  return clean;
}

function ensureDataDir() {
  fs.mkdirSync(DATA_DIR, { recursive: true });
}

export function sha256(value) {
  return crypto.createHash('sha256').update(String(value)).digest('hex');
}

export function generatePin() {
  return String(crypto.randomInt(100000, 1000000));
}

export function generateSecret(bytes = 24) {
  return crypto.randomBytes(bytes).toString('hex');
}

const VIRTUAL_IFACE_RE = /(vethernet|wsl|hyper-v|virtualbox|vmware|vmnet|vbox|docker|br-|tun\b|tap\b|tailscale|zerotier|hamachi|loopback)/i;

export function getLanAddresses() {
  const ifaces = os.networkInterfaces();
  const addresses = [];
  for (const [name, entries] of Object.entries(ifaces)) {
    if (!entries) continue;
    for (const entry of entries) {
      if (entry.family === 'IPv4' && !entry.internal) {
        if (!entry.address.startsWith('169.254.')) {
          addresses.push({ interface: name, address: entry.address });
        }
      }
    }
  }
  addresses.sort((a, b) => {
    const av = VIRTUAL_IFACE_RE.test(a.interface) ? 1 : 0;
    const bv = VIRTUAL_IFACE_RE.test(b.interface) ? 1 : 0;
    if (av !== bv) return av - bv;
    return a.interface.localeCompare(b.interface);
  });
  return addresses;
}

export function resolveAppDataDir() {
  const override = process.env.ANTIGRAVITY_SIDECAR_APP_DATA_DIR || process.env.ANTIGRAVITY_APP_DATA_DIR;
  if (override && fs.existsSync(path.join(override, 'brain'))) {
    return path.resolve(override);
  }
  const executableData = process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR;
  if (executableData) {
    let dir = path.resolve(executableData);
    while (dir !== path.dirname(dir)) {
      if (path.basename(dir) === 'sidecar_data') {
        const candidate = path.dirname(dir);
        if (fs.existsSync(path.join(candidate, 'brain'))) return candidate;
      }
      dir = path.dirname(dir);
    }
  }
  const fallback = path.join(os.homedir(), '.gemini', 'antigravity');
  if (fs.existsSync(path.join(fallback, 'brain'))) return fallback;
  return fallback;
}

export function resolveGeminiConfigRoot() {
  return path.join(os.homedir(), '.gemini');
}

export class ConfigStore {
  #state;
  #pin;
  #pairingSecret;
  #failedAttempts = new Map(); // ip -> { count, lockedUntil }
  #dataDir;
  #configPath;
  #auditLogPath;

  constructor(dataDir = DATA_DIR) {
    this.#dataDir = dataDir;
    this.#configPath = path.join(this.#dataDir, 'bridge-config.json');
    this.#auditLogPath = path.join(this.#dataDir, 'command-audit.jsonl');
    fs.mkdirSync(this.#dataDir, { recursive: true });
    this.#state = this.#load();
    this.#pin = generatePin();
    this.#pairingSecret = generateSecret(16);
  }

  #load() {
    const defaults = {
      port: Number(process.env.ANTIGRAVITY_REMOTE_PORT) || DEFAULT_PORT,
      discoveryPort: Number(process.env.ANTIGRAVITY_REMOTE_DISCOVERY_PORT) || DEFAULT_DISCOVERY_PORT,
      deviceName: os.hostname(),
      allowScreenWatch: true,
      allowWorkspaceExec: false,
      defaultModel: DEFAULT_MODEL_ID,
      devices: [], // { id, name, platform, tokenHash, createdAt, lastSeenAt }
      extraWorkspaces: [],
    };
    try {
      if (fs.existsSync(this.#configPath)) {
        const raw = JSON.parse(fs.readFileSync(this.#configPath, 'utf-8'));
        const loaded = {
          ...defaults,
          ...raw,
          defaultModel: normalizeDefaultModel(raw.defaultModel),
          devices: Array.isArray(raw.devices) ? raw.devices : [],
          extraWorkspaces: Array.isArray(raw.extraWorkspaces) ? raw.extraWorkspaces : [],
        };
        if (raw.defaultModel !== loaded.defaultModel) {
          this.#save(loaded);
        }
        return loaded;
      }
    } catch {
      // Corrupt config falls back safely to defaults
    }
    this.#save(defaults);
    return defaults;
  }

  #save(next = this.#state) {
    fs.mkdirSync(this.#dataDir, { recursive: true });
    const tmp = `${this.#configPath}.tmp`;
    fs.writeFileSync(tmp, JSON.stringify(next, null, 2), 'utf-8');
    fs.renameSync(tmp, this.#configPath);
  }

  get port() {
    return this.#state.port;
  }

  get discoveryPort() {
    return this.#state.discoveryPort;
  }

  get dataDir() {
    return this.#dataDir;
  }

  get deviceName() {
    return this.#state.deviceName;
  }

  get allowScreenWatch() {
    return Boolean(this.#state.allowScreenWatch);
  }

  get allowWorkspaceExec() {
    return Boolean(this.#state.allowWorkspaceExec);
  }

  get defaultModel() {
    return normalizeDefaultModel(this.#state.defaultModel);
  }

  get pairingPin() {
    return this.#pin;
  }

  get pairingSecret() {
    return this.#pairingSecret;
  }

  get extraWorkspaces() {
    return [...this.#state.extraWorkspaces];
  }

  rotatePairingCredentials() {
    this.#pin = generatePin();
    this.#pairingSecret = generateSecret(16);
    return { pin: this.#pin, pairingSecret: this.#pairingSecret };
  }

  updateSettings({ allowScreenWatch, allowWorkspaceExec, defaultModel, deviceName }) {
    if (typeof allowScreenWatch === 'boolean') this.#state.allowScreenWatch = allowScreenWatch;
    if (typeof allowWorkspaceExec === 'boolean') this.#state.allowWorkspaceExec = allowWorkspaceExec;
    if (typeof defaultModel === 'string' && defaultModel.trim()) {
      this.#state.defaultModel = normalizeDefaultModel(defaultModel);
    }
    if (typeof deviceName === 'string' && deviceName.trim()) this.#state.deviceName = deviceName.trim();
    this.#save();
    return this.publicSettings();
  }

  addExtraWorkspace(dirPath) {
    const resolved = path.resolve(String(dirPath || '').trim());
    if (!resolved || !fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) {
      throw new Error(`Directory does not exist: ${dirPath}`);
    }
    if (!this.#state.extraWorkspaces.includes(resolved)) {
      this.#state.extraWorkspaces.push(resolved);
      this.#save();
    }
    return this.extraWorkspaces;
  }

  publicSettings() {
    return {
      port: this.#state.port,
      discoveryPort: this.#state.discoveryPort,
      deviceName: this.#state.deviceName,
      allowScreenWatch: this.allowScreenWatch,
      allowWorkspaceExec: this.allowWorkspaceExec,
      defaultModel: this.defaultModel,
      extraWorkspaces: this.extraWorkspaces,
    };
  }

  listDevices() {
    return this.#state.devices.map((d) => ({
      id: d.id,
      name: d.name,
      platform: d.platform,
      createdAt: d.createdAt,
      lastSeenAt: d.lastSeenAt,
    }));
  }

  verifyPairingAttempt(clientIp, { pin, pairingSecret, deviceName, platform }) {
    const now = Date.now();
    const record = this.#failedAttempts.get(clientIp) || { count: 0, lockedUntil: 0 };
    if (record.lockedUntil > now) {
      const waitSec = Math.ceil((record.lockedUntil - now) / 1000);
      return { ok: false, status: 429, error: `Too many pairing attempts. Retry in ${waitSec}s.` };
    }

    const pinMatch = typeof pin === 'string' && pin.trim() === this.#pin;
    const secretMatch = typeof pairingSecret === 'string' && pairingSecret.trim() === this.#pairingSecret;
    if (!pinMatch && !secretMatch) {
      record.count += 1;
      if (record.count >= 5) {
        record.lockedUntil = now + 60_000;
        record.count = 0;
      }
      this.#failedAttempts.set(clientIp, record);
      return { ok: false, status: 401, error: 'Invalid pairing PIN or QR token.' };
    }

    this.#failedAttempts.delete(clientIp);
    const token = generateSecret(32);
    const device = {
      id: crypto.randomUUID(),
      name: String(deviceName || 'Mobile Device').slice(0, 64),
      platform: String(platform || 'android').slice(0, 32),
      tokenHash: sha256(token),
      createdAt: new Date().toISOString(),
      lastSeenAt: new Date().toISOString(),
    };
    this.#state.devices.push(device);
    this.#save();
    return {
      ok: true,
      token,
      device: {
        id: device.id,
        name: device.name,
        platform: device.platform,
        createdAt: device.createdAt,
      },
    };
  }

  authenticateToken(token) {
    if (!token || typeof token !== 'string') return null;
    const hash = sha256(token.trim());
    const found = this.#state.devices.find((d) => {
      try {
        return crypto.timingSafeEqual(Buffer.from(d.tokenHash, 'hex'), Buffer.from(hash, 'hex'));
      } catch {
        return false;
      }
    });
    if (!found) return null;
    const now = Date.now();
    const prev = found.lastSeenAt ? Date.parse(found.lastSeenAt) : 0;
    if (!prev || now - prev > 30_000) {
      found.lastSeenAt = new Date(now).toISOString();
      this.#save();
    }
    return { id: found.id, name: found.name, platform: found.platform };
  }

  revokeDevice(deviceId) {
    const before = this.#state.devices.length;
    this.#state.devices = this.#state.devices.filter((d) => d.id !== deviceId);
    if (this.#state.devices.length !== before) {
      this.#save();
      return true;
    }
    return false;
  }

  buildQrPayload() {
    const hosts = [...new Set(getLanAddresses().map((x) => x.address))].slice(0, 6);
    return {
      service: 'antigravity-remote',
      version: 1,
      name: this.#state.deviceName,
      hosts,
      port: this.#state.port,
      pin: this.#pin,
      pairingSecret: this.#pairingSecret,
    };
  }

  appendAudit(entry) {
    fs.mkdirSync(this.#dataDir, { recursive: true });
    const line = JSON.stringify({ ts: new Date().toISOString(), ...entry });
    fs.appendFileSync(this.#auditLogPath, `${line}\n`, 'utf-8');
  }

  readRecentAudit(limit = 50) {
    try {
      if (!fs.existsSync(this.#auditLogPath)) return [];
      const lines = fs.readFileSync(this.#auditLogPath, 'utf-8').trim().split(/\r?\n/).filter(Boolean);
      return lines.slice(-limit).reverse().map((l) => {
        try { return JSON.parse(l); } catch { return null; }
      }).filter(Boolean);
    } catch {
      return [];
    }
  }
}
