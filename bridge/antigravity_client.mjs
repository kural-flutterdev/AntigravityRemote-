import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { DATA_DIR, resolveGeminiConfigRoot } from './config.mjs';

const execFileAsync = promisify(execFile);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PROJECT_MAP_PATH = path.join(DATA_DIR, 'project-map.json');

let sqliteModulePromise = null;
async function loadSqlite() {
  if (!sqliteModulePromise) {
    sqliteModulePromise = import('node:sqlite').catch(() => null);
  }
  return sqliteModulePromise;
}

function uriToFsPath(rawUri) {
  if (!rawUri || typeof rawUri !== 'string') return null;
  let cleaned = rawUri.trim();
  if (!cleaned.startsWith('file:///')) return null;
  try {
    cleaned = decodeURIComponent(cleaned.replace(/^file:\/+/, ''));
  } catch {
    cleaned = cleaned.replace(/^file:\/+/, '');
  }
  // On Windows: "d:/foo/bar" -> "D:\\foo\\bar"
  if (/^[a-z]:[\\/]/i.test(cleaned)) {
    cleaned = cleaned[0].toUpperCase() + cleaned.slice(1);
  }
  return path.resolve(cleaned.replace(/\//g, path.sep));
}

function isIgnoredWorkspacePath(fsPath) {
  const lower = fsPath.toLowerCase();
  if (lower === 'c:\\windows\\system32') return true;
  if (lower.includes('\\.gemini\\antigravity\\playground\\') && !fs.existsSync(fsPath)) {
    return true;
  }
  return false;
}

function getAntigravityGlobalStorageDir() {
  if (process.platform === 'win32') {
    const appDataRoaming = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    return path.join(appDataRoaming, 'Antigravity', 'User', 'globalStorage');
  }
  if (process.platform === 'darwin') {
    return path.join(os.homedir(), 'Library', 'Application Support', 'Antigravity', 'User', 'globalStorage');
  }
  const configHome = process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
  return path.join(configHome, 'Antigravity', 'User', 'globalStorage');
}

export const DEFAULT_MODEL_ID = 'gemini-4-hydrogen-xhigh';

export const AVAILABLE_MODELS = [
  { id: 'gemini-4-hydrogen-xhigh', label: 'Gemini 4 Hydrogen (XHigh)', tier: 'fast' },
  { id: 'gemini-4-hydrogen-high', label: 'Gemini 4 Hydrogen (High)', tier: 'fast' },
  { id: 'gemini-4-hydrogen-medium', label: 'Gemini 4 Hydrogen (Medium)', tier: 'fast' },
  { id: 'gemini-4-neon-xhigh', label: 'Gemini 4 Neon (XHigh)', tier: 'frontier' },
  { id: 'gemini-4-neon-high', label: 'Gemini 4 Neon (High)', tier: 'frontier' },
  { id: 'gemini-4-carbon-high', label: 'Gemini 4 Carbon (High)', tier: 'frontier' },
  { id: 'gemini-pro-orchestrator-neon', label: 'Orchestrator (Neon)', tier: 'orchestrator' },
];

const LEGACY_MODEL_ALIASES = {
  flash: 'gemini-4-hydrogen-xhigh',
  pro: 'gemini-4-neon-high',
  flash_lite: 'gemini-4-hydrogen-medium',
};

export function normalizeModelId(modelId) {
  const clean = String(modelId || '').trim();
  if (!clean) return DEFAULT_MODEL_ID;
  return LEGACY_MODEL_ALIASES[clean] || clean;
}

const SLASH_COMMAND_PROMPTS = {
  plan: {
    withTask: (task) =>
      `[Mode: Plan]\nCarefully inspect the relevant code and design a clear, step-by-step implementation plan before making edits. Identify affected files, edge cases, and verification steps.\n\nTask: ${task}`,
    bare: () =>
      '[Mode: Plan]\nReview the current conversation and workspace state, then present a clear, step-by-step plan before making any edits.',
  },
  boost: {
    withTask: (task) =>
      `[Mode: Boost — Deep Thinking & Rigorous Verification]\nApproach this with deep technical analysis: evaluate edge cases and trade-offs, plan carefully, implement cleanly, and rigorously verify everything with tests and checks.\n\nTask: ${task}`,
    bare: () =>
      '[Mode: Boost — Deep Thinking & Rigorous Verification]\nApply deep analysis, double-check edge cases, and rigorously verify the current task with tests and checks.',
  },
  goal: {
    withTask: (task) =>
      `[Mode: Goal — Autonomous End-to-End Execution]\nTreat this as a complete end-to-end goal. Plan, implement, run tests/checks, fix any issues you uncover, and do not stop until the goal is fully achieved and verified.\n\nGoal: ${task}`,
    bare: () =>
      '[Mode: Goal — Autonomous End-to-End Execution]\nContinue driving the current task end-to-end: implement remaining steps, run tests/checks, fix any failures, and verify completion.',
  },
  swarm: {
    withTask: (task) =>
      `[Mode: Swarm — Parallel Multi-Agent Coordination]\nBreak this task into independent workstreams or review angles, coordinate parallel subagents/workers where helpful, and synthesize a unified, verified result.\n\nTask: ${task}`,
    bare: () =>
      '[Mode: Swarm — Parallel Multi-Agent Coordination]\nBreak the current task into independent workstreams, run parallel investigation/verification where helpful, and synthesize the results.',
  },
};

export function expandSlashCommand(rawPrompt) {
  const trimmed = String(rawPrompt || '').trim();
  const match = trimmed.match(/^\/(plan|boost|goal|swarm)(?:\s+([\s\S]*))?$/i);
  if (!match) return trimmed;
  const cmd = match[1].toLowerCase();
  const rest = (match[2] || '').trim();
  const handler = SLASH_COMMAND_PROMPTS[cmd];
  if (!handler) return trimmed;
  return rest ? handler.withTask(rest) : handler.bare();
}

export class AntigravityClient {
  #lsAddress;
  #csrfToken;
  #agentApiExe;
  #projectsCache = { at: 0, items: [] };
  #pendingQueues = new Map(); // conversationId -> Array<{ text, model, queuedAt }>
  #uuidProjectMap = new Map(); // uuid projectId -> { id, name, path, exists, source }
  #resolvingIds = new Set();
  #stateDbFoldersCache = { at: 0, paths: [] };

  constructor() {
    this.#lsAddress = process.env.ANTIGRAVITY_LS_ADDRESS || '';
    this.#csrfToken = process.env.ANTIGRAVITY_CSRF_TOKEN || '';
    this.#agentApiExe = process.env.ANTIGRAVITY_AGENTAPI_EXE || '';
    this.#loadUuidProjectMap();
  }

  #loadUuidProjectMap() {
    try {
      if (fs.existsSync(PROJECT_MAP_PATH)) {
        const raw = JSON.parse(fs.readFileSync(PROJECT_MAP_PATH, 'utf-8'));
        for (const [uuid, info] of Object.entries(raw || {})) {
          if (UUID_RE.test(uuid) && info?.path) {
            this.#uuidProjectMap.set(uuid, {
              id: uuid,
              name: info.name || path.basename(info.path),
              path: info.path,
              exists: fs.existsSync(info.path),
              source: 'antigravity',
            });
          }
        }
      }
    } catch {
      // Ignore corrupt cache
    }
  }

  #saveUuidProjectMap() {
    try {
      fs.mkdirSync(DATA_DIR, { recursive: true });
      const obj = {};
      for (const [uuid, info] of this.#uuidProjectMap.entries()) {
        obj[uuid] = { name: info.name, path: info.path };
      }
      fs.writeFileSync(PROJECT_MAP_PATH, JSON.stringify(obj, null, 2), 'utf-8');
    } catch {
      // Non-fatal
    }
  }

  get isConnected() {
    return Boolean(this.#lsAddress && this.#csrfToken);
  }

  get hasAgentApiExe() {
    return Boolean(this.#agentApiExe && fs.existsSync(this.#agentApiExe));
  }

  get isSidecarEnvironment() {
    return Boolean(this.isConnected && process.env.ANTIGRAVITY_SIDECAR_WEB_PORT);
  }

  get statusSummary() {
    return {
      connected: this.isConnected,
      sidecarMode: this.isSidecarEnvironment,
      hasAgentApiExe: this.hasAgentApiExe,
      lsAddress: this.#lsAddress ? this.#lsAddress.replace(/^https?:\/\//, '') : null,
      hostConversationId: process.env.ANTIGRAVITY_CONVERSATION_ID || null,
      hostProjectId: process.env.ANTIGRAVITY_PROJECT_ID || null,
    };
  }

  async #rpc(method, body = {}) {
    if (!this.isConnected) {
      throw new Error(
        'Antigravity Language Server credentials are unavailable. Enable and run the Antigravity Remote sidecar inside Antigravity Desktop App.'
      );
    }
    const url = `http://${this.#lsAddress}/product.v1.ConversationService/${method}`;
    const res = await fetch(url, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Connect-Protocol-Version': '1',
        'x-antigravity-csrf-token': this.#csrfToken,
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(15_000),
    });
    const text = await res.text();
    let parsed = {};
    try {
      parsed = text ? JSON.parse(text) : {};
    } catch {
      parsed = { raw: text };
    }
    if (!res.ok) {
      const msg = parsed?.message || parsed?.error || `HTTP ${res.status}: ${text.slice(0, 200)}`;
      throw new Error(msg);
    }
    return parsed;
  }

  async listConversations({ pageSize = 100, pageToken, projectId, includeArchived = false } = {}) {
    const payload = {
      pageSize: Math.min(Math.max(Number(pageSize) || 100, 1), 100),
      includeArchived: Boolean(includeArchived),
    };
    if (pageToken) payload.pageToken = pageToken;
    if (projectId) payload.projectId = projectId;
    return this.#rpc('ListConversations', payload);
  }

  async getConversation(conversationId) {
    return this.#rpc('GetConversation', { conversationId });
  }

  async createConversation({ prompt, title, model, projectId, tags } = {}) {
    const body = {};
    if (title && String(title).trim()) body.title = String(title).trim();
    if (model && String(model).trim()) body.model = String(model).trim();

    let resolvedPathHint = null;
    if (projectId && projectId !== 'outside-of-project' && String(projectId).trim()) {
      const trimmed = String(projectId).trim();
      if (UUID_RE.test(trimmed)) {
        body.projectId = trimmed;
      } else {
        // Look up if we know a UUID for this local/legacy project path
        const match = this.listProjects().find((p) => p.id === trimmed || p.path === trimmed);
        if (match) {
          const uuidEntry = [...this.#uuidProjectMap.entries()].find(
            ([, info]) => info.path.toLowerCase() === match.path.toLowerCase()
          );
          if (uuidEntry) {
            body.projectId = uuidEntry[0];
          } else {
            resolvedPathHint = match.path;
          }
        }
      }
    }

    body.tags = Array.isArray(tags) && tags.length ? tags : ['remote-mobile'];
    if (prompt && String(prompt).trim()) {
      const text = resolvedPathHint
        ? `[Target workspace: ${resolvedPathHint}]\n\n${String(prompt)}`
        : String(prompt);
      body.prompt = [{ text }];
    }
    return this.#rpc('CreateConversation', body);
  }

  async updateConversation(conversationId, annotations) {
    return this.#rpc('UpdateConversation', { conversationId, annotations });
  }

  async deleteConversation(conversationId) {
    return this.#rpc('DeleteConversation', { conversationId });
  }

  async #execAgentApi(args, { projectId } = {}) {
    const env = { ...process.env };
    if (projectId && projectId !== 'outside-of-project' && UUID_RE.test(projectId)) {
      env.ANTIGRAVITY_PROJECT_ID = projectId;
    }

    let file = this.#agentApiExe;
    let execArgs = ['agentapi', ...args];
    if (!file || !fs.existsSync(file)) {
      const binName = process.platform === 'win32' ? 'agy.bat' : 'agy';
      const localBin = path.join(os.homedir(), '.gemini', 'antigravity', 'bin', binName);
      if (process.platform === 'win32' && fs.existsSync(localBin)) {
        file = 'cmd.exe';
        execArgs = ['/c', localBin, ...args];
      } else if (fs.existsSync(localBin)) {
        file = localBin;
        execArgs = args;
      } else {
        file = 'agy';
        execArgs = args;
      }
    }

    const { stdout, stderr } = await execFileAsync(file, execArgs, {
      encoding: 'utf-8',
      env,
      timeout: 30_000,
      windowsHide: true,
    });
    const trimmed = (stdout || '').trim();
    let parsed = {};
    if (trimmed) {
      try {
        parsed = JSON.parse(trimmed);
      } catch {
        parsed = { raw: trimmed };
      }
    }
    if (parsed?.error) {
      throw new Error(parsed.error);
    }
    if (!trimmed && stderr && stderr.trim()) {
      throw new Error(stderr.trim());
    }
    return parsed;
  }

  async getConversationMetadata(conversationId) {
    return this.#execAgentApi(['get-conversation-metadata', conversationId]);
  }

  async sendMessageToConversation(conversationId, message, { model, projectId, asUser = true } = {}) {
    const cleanMsg = String(message || '').trim();
    if (!cleanMsg) throw new Error('Message cannot be empty.');
    if (!conversationId) throw new Error('conversationId is required.');

    const args = ['send-message'];
    if (asUser) {
      args.push('--as-user');
      if (model && String(model).trim()) {
        args.push('--model', String(model).trim());
      }
    }
    args.push(conversationId, cleanMsg);

    try {
      return await this.#execAgentApi(args, { projectId });
    } catch (err) {
      const msg = String(err?.message || err);
      if (asUser && /only be used by a sidecar|as-user/i.test(msg)) {
        try {
          return await this.#execAgentApi(['send-message', conversationId, cleanMsg], { projectId });
        } catch (fallbackErr) {
          const fallbackMsg = String(fallbackErr?.message || fallbackErr);
          if (/running|busy|in progress|active turn/i.test(fallbackMsg)) {
            return this.enqueueFollowUp(conversationId, cleanMsg, { model, projectId });
          }
          throw fallbackErr;
        }
      }
      if (asUser && /running|busy|in progress|active turn/i.test(msg)) {
        return this.enqueueFollowUp(conversationId, cleanMsg, { model, projectId });
      }
      throw err;
    }
  }

  enqueueFollowUp(conversationId, text, { model, projectId } = {}) {
    if (!this.#pendingQueues.has(conversationId)) {
      this.#pendingQueues.set(conversationId, []);
    }
    const q = this.#pendingQueues.get(conversationId);
    const entry = {
      id: `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
      text,
      model,
      projectId,
      queuedAt: new Date().toISOString(),
    };
    q.push(entry);
    return { queued: true, queueLength: q.length, entry };
  }

  getQueueFor(conversationId) {
    return (this.#pendingQueues.get(conversationId) || []).map((x) => ({
      id: x.id,
      text: x.text,
      model: x.model,
      queuedAt: x.queuedAt,
    }));
  }

  async processQueueIfIdle(conversationId, runState) {
    if (runState !== 'RUN_STATE_IDLE') return null;
    const q = this.#pendingQueues.get(conversationId);
    if (!q || !q.length) return null;
    const next = q.shift();
    if (!q.length) this.#pendingQueues.delete(conversationId);
    return this.sendMessageToConversation(conversationId, next.text, {
      model: next.model,
      projectId: next.projectId,
      asUser: true,
    });
  }

  async refreshDesktopWorkspacesFromStateDb() {
    const now = Date.now();
    if (now - this.#stateDbFoldersCache.at < 10_000 && this.#stateDbFoldersCache.paths.length > 0) {
      return this.#stateDbFoldersCache.paths;
    }
    const found = [];
    try {
      const dbPath = path.join(getAntigravityGlobalStorageDir(), 'state.vscdb');
      if (!fs.existsSync(dbPath)) return found;
      const sqlite = await loadSqlite();
      if (!sqlite?.DatabaseSync) return found;

      const db = new sqlite.DatabaseSync(dbPath, { readOnly: true });
      try {
        const recentRow = db
          .prepare("SELECT value FROM ItemTable WHERE key = 'history.recentlyOpenedPathsList'")
          .get();
        if (recentRow?.value) {
          const parsed = JSON.parse(String(recentRow.value));
          for (const e of parsed?.entries || []) {
            const rawUri = e?.folderUri || e?.workspace?.configPath;
            const p = uriToFsPath(rawUri);
            if (p) found.push(p);
          }
        }
        const sbRow = db
          .prepare("SELECT value FROM ItemTable WHERE key = 'antigravityUnifiedStateSync.sidebarWorkspaces'")
          .get();
        if (sbRow?.value) {
          const decoded = Buffer.from(String(sbRow.value), 'base64').toString('latin1');
          const matches = decoded.match(/file:\/\/\/[A-Za-z0-9%_./-]+/g) || [];
          for (const m of matches) {
            const p = uriToFsPath(m);
            if (p) found.push(p);
          }
        }
      } finally {
        db.close();
      }
      this.#stateDbFoldersCache = { at: now, paths: found };
      this.#projectsCache.at = 0;
    } catch {
      // Non-fatal if state.vscdb is locked or unavailable
    }
    return found;
  }

  #readDesktopWorkspacePaths() {
    const discovered = [];
    const pushUriOrPath = (val) => {
      if (!val || typeof val !== 'string') return;
      const fsPath = val.startsWith('file:///') ? uriToFsPath(val) : path.resolve(val);
      if (!fsPath) return;
      if (fsPath.toLowerCase().endsWith('.json')) {
        if (fs.existsSync(fsPath)) {
          try {
            const ws = JSON.parse(fs.readFileSync(fsPath, 'utf-8'));
            for (const folder of ws?.folders || []) {
              if (folder?.path) {
                const resolved = path.isAbsolute(folder.path)
                  ? path.resolve(folder.path)
                  : path.resolve(path.dirname(fsPath), folder.path);
                discovered.push(resolved);
              }
            }
          } catch {
            // Ignore malformed workspace.json
          }
        }
        return;
      }
      discovered.push(fsPath);
    };

    // 1. Antigravity Desktop globalStorage/storage.json (profileAssociations + backupWorkspaces)
    try {
      const storagePath = path.join(getAntigravityGlobalStorageDir(), 'storage.json');
      if (fs.existsSync(storagePath)) {
        const st = JSON.parse(fs.readFileSync(storagePath, 'utf-8'));
        for (const f of st?.backupWorkspaces?.folders || []) {
          pushUriOrPath(f?.folderUri);
        }
        for (const uri of Object.keys(st?.profileAssociations?.workspaces || {})) {
          pushUriOrPath(uri);
        }
      }
    } catch {
      // Ignore
    }

    // 2. Cached state.vscdb sidebarWorkspaces & recentlyOpenedPathsList
    for (const p of this.#stateDbFoldersCache.paths) {
      pushUriOrPath(p);
    }

    // 3. Antigravity CLI settings.json trustedWorkspaces
    try {
      const cliSettings = path.join(resolveGeminiConfigRoot(), 'antigravity-cli', 'settings.json');
      if (fs.existsSync(cliSettings)) {
        const s = JSON.parse(fs.readFileSync(cliSettings, 'utf-8'));
        for (const p of s?.trustedWorkspaces || []) {
          pushUriOrPath(p);
        }
      }
    } catch {
      // Ignore
    }

    // 4. ~/.gemini/trustedFolders.json
    try {
      const tfPath = path.join(resolveGeminiConfigRoot(), 'trustedFolders.json');
      if (fs.existsSync(tfPath)) {
        const tf = JSON.parse(fs.readFileSync(tfPath, 'utf-8'));
        for (const p of Object.keys(tf || {})) {
          pushUriOrPath(p);
        }
      }
    } catch {
      // Ignore
    }

    return discovered;
  }

  listProjects(extraWorkspaces = []) {
    const now = Date.now();
    if (now - this.#projectsCache.at < 3000 && !extraWorkspaces.length && this.#projectsCache.items.length > 0) {
      return this.#projectsCache.items;
    }

    const byLowerPath = new Map();
    const upsert = (rawPath, { id, source, priority = 1 }) => {
      if (!rawPath) return;
      const normalized = path.resolve(rawPath);
      if (isIgnoredWorkspacePath(normalized)) return;
      const key = normalized.toLowerCase();
      const exists = fs.existsSync(normalized);
      const existing = byLowerPath.get(key);
      if (!existing) {
        byLowerPath.set(key, {
          id: id || `local:${normalized}`,
          name: path.basename(normalized) || normalized,
          path: normalized,
          exists,
          source,
          _priority: priority,
        });
      } else {
        // Prefer real UUID ids over local:/slug ids
        if (id && UUID_RE.test(id)) {
          existing.id = id;
          existing.source = 'antigravity';
        } else if (priority > existing._priority && !UUID_RE.test(existing.id)) {
          existing.id = id || existing.id;
        }
      }
    };

    // 1. UUID-mapped Antigravity 2.0 projects (highest priority for id)
    for (const [uuid, info] of this.#uuidProjectMap.entries()) {
      upsert(info.path, { id: uuid, source: 'antigravity', priority: 5 });
    }

    // 2. Desktop App workspaces (storage.json, state.vscdb, trustedWorkspaces, trustedFolders)
    for (const p of this.#readDesktopWorkspacePaths()) {
      upsert(p, { id: `local:${path.resolve(p)}`, source: 'antigravity', priority: 3 });
    }

    // 3. ~/.gemini/projects.json
    try {
      const projectsPath = path.join(resolveGeminiConfigRoot(), 'projects.json');
      if (fs.existsSync(projectsPath)) {
        const data = JSON.parse(fs.readFileSync(projectsPath, 'utf-8'));
        for (const [fsPath, id] of Object.entries(data?.projects || {})) {
          upsert(fsPath, { id, source: 'antigravity', priority: 2 });
        }
      }
    } catch {
      // Ignore malformed projects.json
    }

    // 4. User-allocated custom folders
    for (const extra of extraWorkspaces) {
      const normalized = path.resolve(extra);
      upsert(normalized, { id: `local:${normalized}`, source: 'custom', priority: 4 });
    }

    const items = [...byLowerPath.values()]
      .sort((a, b) => {
        if (a.exists !== b.exists) return a.exists ? -1 : 1;
        return a.name.toLowerCase().localeCompare(b.name.toLowerCase());
      })
      .map(({ _priority, ...rest }) => rest);

    this.#projectsCache = { at: now, items };
    return items;
  }

  getProjectLabel(projectId) {
    if (!projectId || projectId === 'outside-of-project') return 'Global';
    const mapped = this.#uuidProjectMap.get(projectId);
    if (mapped) return mapped.name;
    const all = this.listProjects();
    const match = all.find((p) => p.id === projectId);
    return match ? match.name : null;
  }

  async resolveProjectIdsFromConversations(conversations) {
    if (!this.isConnected) return;
    const missing = new Map(); // projectId -> sampleConvId
    for (const c of conversations) {
      const pid = c.projectId || c.metadata?.projectId;
      if (!pid || pid === 'outside-of-project') continue;
      if (this.#uuidProjectMap.has(pid) || this.#resolvingIds.has(pid)) continue;
      if (!missing.has(pid)) missing.set(pid, c.id);
    }
    if (missing.size === 0) return;

    let changed = false;
    await Promise.all(
      [...missing.entries()].map(async ([pid, convId]) => {
        this.#resolvingIds.add(pid);
        try {
          const meta = await this.getConversationMetadata(convId);
          const m = meta?.response?.conversationMetadata?.metadata;
          const wsList = m?.workspaces || [];
          const uri = wsList[0]?.workspaceFolderAbsoluteUri || m?.workspaceUris?.[0] || '';
          const winPath = uriToFsPath(uri);
          if (winPath) {
            this.#uuidProjectMap.set(pid, {
              id: pid,
              name: path.basename(winPath) || pid.slice(0, 8),
              path: winPath,
              exists: fs.existsSync(winPath),
              source: 'antigravity',
            });
            changed = true;
          }
        } catch {
          // Ignore single metadata lookup failure
        } finally {
          this.#resolvingIds.delete(pid);
        }
      })
    );
    if (changed) {
      this.#projectsCache.at = 0;
      this.#saveUuidProjectMap();
    }
  }
}
