import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

import { AVAILABLE_MODELS, AntigravityClient, expandSlashCommand, normalizeModelId } from './antigravity_client.mjs';
import { ConfigStore, DATA_DIR, getLanAddresses, resolveAppDataDir } from './config.mjs';
import { LanDiscovery } from './discovery.mjs';
import { generateQrSvg } from './qr_svg.mjs';
import { ScreenStreamManager, resolvePythonCommand } from './screen_manager.mjs';
import { TranscriptStore, isValidConversationId } from './transcript_watcher.mjs';
import {
  enableAdbReverse,
  execWorkspaceShellCommand,
  getGitDiff,
  getSetupChecks,
  getSystemTelemetry,
  inspectGitWorkspace,
  listWorkspaceDirectory,
  readWorkspaceFile,
} from './workspace_inspector.mjs';
import { acceptWebSocketUpgrade } from './ws_server.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const DASHBOARD_HTML_PATH = path.join(__dirname, 'public', 'index.html');
const DEFAULT_APK_DOWNLOAD_URL = 'https://github.com/kural-flutterdev/AntigravityRemote-/raw/main/releases/AntigravityRemote.apk';

const MIME = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.bmp': 'image/bmp',
  '.heic': 'image/heic',
  '.heif': 'image/heif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.pdf': 'application/pdf',
  '.csv': 'text/csv; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.md': 'text/markdown; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
  '.log': 'text/plain; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.wasm': 'application/wasm',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.map': 'application/json; charset=utf-8',
};

const MAX_UPLOAD_BYTES = 25 * 1024 * 1024;
const IMAGE_EXTENSIONS = new Set(['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.heic', '.heif']);

function sanitizeUploadFilename(rawName) {
  let decoded = String(rawName || '').trim();
  try {
    decoded = decodeURIComponent(decoded);
  } catch {
    // Keep original if not valid URI encoding
  }
  const base = path.basename(decoded.replace(/\\/g, '/'));
  const cleaned = base
    .replace(/[\x00-\x1f<>:"/\\|?*]/g, '_')
    .replace(/\s+/g, ' ')
    .trim();
  if (!cleaned || cleaned === '.' || cleaned === '..') {
    return 'upload.bin';
  }
  if (cleaned.length <= 120) return cleaned;
  const ext = path.extname(cleaned);
  const stem = cleaned.slice(0, Math.max(1, 120 - ext.length));
  return `${stem}${ext}`;
}

function inferUploadMimeType(filename, headerMime = '') {
  const ext = path.extname(filename).toLowerCase();
  if (MIME[ext]) return MIME[ext].split(';')[0];
  const cleanHeader = String(headerMime || '').split(';')[0].trim().toLowerCase();
  if (cleanHeader && cleanHeader !== 'application/octet-stream') return cleanHeader;
  return 'application/octet-stream';
}

function isImageUpload(filename, mimeType) {
  const ext = path.extname(filename).toLowerCase();
  return IMAGE_EXTENSIONS.has(ext) || String(mimeType || '').toLowerCase().startsWith('image/');
}

function formatByteSize(bytes) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function readBinaryBody(req, maxBytes = MAX_UPLOAD_BYTES) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    let settled = false;
    req.on('data', (chunk) => {
      if (settled) return;
      total += chunk.length;
      if (total > maxBytes) {
        settled = true;
        const err = new Error(`Upload exceeds ${Math.round(maxBytes / (1024 * 1024))} MB limit.`);
        err.statusCode = 413;
        reject(err);
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (!settled) {
        settled = true;
        resolve(Buffer.concat(chunks));
      }
    });
    req.on('error', (err) => {
      if (!settled) {
        settled = true;
        reject(err);
      }
    });
  });
}

function saveUploadedFile({ uploadsDir, rawName, contentType, buffer }) {
  fs.mkdirSync(uploadsDir, { recursive: true });
  const safeName = sanitizeUploadFilename(rawName);
  const mimeType = inferUploadMimeType(safeName, contentType);
  const isImage = isImageUpload(safeName, mimeType);
  const savedName = `${Date.now()}-${crypto.randomBytes(4).toString('hex')}-${safeName}`;
  const targetPath = path.resolve(uploadsDir, savedName);
  if (!targetPath.startsWith(uploadsDir + path.sep)) {
    throw new Error('Invalid upload path.');
  }
  fs.writeFileSync(targetPath, buffer);
  return {
    id: savedName,
    savedName,
    name: safeName,
    path: targetPath,
    size: buffer.length,
    mimeType,
    isImage,
    url: `/api/uploads/${encodeURIComponent(savedName)}`,
  };
}

function resolveUploadedAttachments(uploadsDir, rawAttachments) {
  if (!Array.isArray(rawAttachments) || rawAttachments.length === 0) return [];
  const resolved = [];
  for (const item of rawAttachments) {
    const rawSaved = String(item?.savedName || item?.id || '').trim();
    const savedName = path.basename(rawSaved);
    if (!savedName || savedName === '.' || savedName === '..' || savedName !== rawSaved) {
      throw new Error('Invalid attachment reference.');
    }
    const targetPath = path.resolve(uploadsDir, savedName);
    if (!targetPath.startsWith(uploadsDir + path.sep) || !fs.existsSync(targetPath)) {
      throw new Error(`Attachment not found on bridge: ${item?.name || savedName}`);
    }
    const stat = fs.statSync(targetPath);
    if (!stat.isFile()) {
      throw new Error(`Invalid attachment file: ${item?.name || savedName}`);
    }
    const name = sanitizeUploadFilename(item?.name || savedName);
    const mimeType = inferUploadMimeType(name, item?.mimeType);
    const isImage = isImageUpload(name, mimeType);
    resolved.push({
      savedName,
      name,
      path: targetPath,
      size: stat.size,
      mimeType,
      isImage,
    });
  }
  return resolved;
}

function formatAttachmentPromptBlock(attachments) {
  const lines = ['[Attached from phone]'];
  for (const att of attachments) {
    lines.push(`- ${att.name} (${att.mimeType}, ${formatByteSize(att.size)}): ${att.path}`);
  }
  lines.push('Use read_file on the attached file path(s) above to inspect them.');
  return lines.join('\n');
}

function resolveWebAppDir(explicitDir = null) {
  const candidates = [
    explicitDir,
    process.env.ANTIGRAVITY_REMOTE_WEB_DIR,
    path.join(__dirname, 'public', 'app'),
    path.join(REPO_ROOT, 'mobile_app', 'build', 'web'),
  ].filter(Boolean);
  for (const dir of candidates) {
    const resolved = path.resolve(dir);
    if (fs.existsSync(path.join(resolved, 'index.html'))) {
      return resolved;
    }
  }
  return null;
}

function escapeHtmlAttr(str) {
  return String(str || '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  }[c]));
}

function buildWebAppNotBuiltHtml(apkDownloadUrl) {
  const safeUrl = escapeHtmlAttr(apkDownloadUrl);
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Antigravity Remote — Mobile Web App</title>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 20px;
      background: #0b101b; color: #e2e8f0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    .card {
      max-width: 460px; width: 100%; background: #131b2e; border: 1px solid #24304d;
      border-radius: 16px; padding: 24px; line-height: 1.5;
    }
    h1 { margin: 0 0 8px; font-size: 20px; }
    p { margin: 0 0 14px; color: #94a3b8; font-size: 14px; }
    a.btn {
      display: inline-block; width: 100%; text-align: center; padding: 12px 16px;
      border-radius: 10px; background: #0284c7; color: #fff; text-decoration: none;
      font-weight: 600; margin-bottom: 14px;
    }
    code {
      display: block; padding: 10px 12px; background: #0f172a; border: 1px solid #24304d;
      border-radius: 8px; font-family: ui-monospace, SFMono-Regular, Consolas, monospace;
      font-size: 12px; color: #cbd5e1; overflow-x: auto;
    }
    .hint { font-size: 12px; color: #94a3b8; margin-top: 12px; margin-bottom: 0; }
  </style>
</head>
<body>
  <main class="card">
    <h1>Antigravity Remote</h1>
    <p>The browser web app has not been built on this PC yet. On Android, install the ready-to-use APK directly:</p>
    <a class="btn" href="${safeUrl}">Download Android APK</a>
    <p style="margin-bottom:8px;">Or build the zero-install browser app on your PC:</p>
    <code>node scripts/setup.mjs --build-web</code>
    <p class="hint">Requires Flutter 3.44+ on the PC. Once built, refresh this page to open the web client.</p>
  </main>
</body>
</html>`;
}

function sendJson(res, status, data) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  });
  res.end(JSON.stringify(data));
}

function readJsonBody(req, maxBytes = 256 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (c) => {
      total += c.length;
      if (total > maxBytes) {
        reject(new Error('Request body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf-8').trim();
      if (!raw) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch {
        reject(new Error('Invalid JSON payload'));
      }
    });
    req.on('error', reject);
  });
}

function isLoopbackRemote(req) {
  const addr = req.socket?.remoteAddress || '';
  return addr === '127.0.0.1' || addr === '::1' || addr === '::ffff:127.0.0.1';
}

async function tryLoadSidecarSdk() {
  try {
    return await import('sidecar_sdk');
  } catch {
    const appData = process.env.ANTIGRAVITY_APP_DATA_DIR || path.join(os.homedir(), '.gemini', 'antigravity');
    const candidate = path.join(appData, 'lib', 'node_modules', 'sidecar_sdk', 'index.mjs');
    if (fs.existsSync(candidate)) {
      return await import(pathToFileURL(candidate).href);
    }
    return null;
  }
}

export async function createBridgeRuntime(options = {}) {
  const config = options.config || new ConfigStore();
  const antigravity = options.antigravity || new AntigravityClient();
  const transcripts = options.transcripts || new TranscriptStore(options.appDataDir || resolveAppDataDir());
  const screenManager = options.screenManager || new ScreenStreamManager();
  const uploadsDir = path.resolve(options.uploadsDir || path.join(config.dataDir || DATA_DIR, 'uploads'));
  screenManager.setEnabled(config.allowScreenWatch);

  const wsClients = new Set();
  const watchedConversations = new Map(); // convId -> { rawCount, updatedAt, runState }
  let convPollTimer = null;
  let lastConversationsSnapshot = [];

  const discovery = new LanDiscovery(config, () => ({
    sidecarConnected: antigravity.isConnected,
  }));

  function broadcastJson(eventObj) {
    const str = JSON.stringify(eventObj);
    for (const client of wsClients) {
      if (!client.isOpen) {
        wsClients.delete(client);
        continue;
      }
      client.sendText(str);
    }
  }

  function revokeDeviceById(deviceId) {
    const targetId = typeof deviceId === 'string' ? deviceId.trim() : '';
    if (!targetId) return false;
    const device = config.listDevices().find((d) => d.id === targetId);
    const revoked = config.revokeDevice(targetId);
    if (!revoked) return false;

    for (const client of [...wsClients]) {
      if (client.meta?.device?.id === targetId) {
        screenManager.removeSubscriber(client);
        wsClients.delete(client);
        try {
          client.sendJson({
            type: 'device_revoked',
            deviceId: targetId,
            reason: 'Device access was revoked on your PC.',
          });
        } catch {}
        try {
          client.close(4001, 'Device revoked');
        } catch {}
      }
    }

    config.appendAudit({
      action: 'device_revoked',
      deviceName: device?.name || targetId,
      summary: device ? `${device.platform} access revoked` : `Revoked ${targetId}`,
    });
    return true;
  }

  async function buildConversationsList(includeArchived = false) {
    if (antigravity.isConnected) {
      if (typeof antigravity.refreshDesktopWorkspacesFromStateDb === 'function') {
        await antigravity.refreshDesktopWorkspacesFromStateDb();
      }
      const page1 = await antigravity.listConversations({ pageSize: 100, includeArchived });
      let raw = page1.conversations || [];
      let nextToken = page1.nextPageToken;
      let pageCount = 1;
      while (nextToken && pageCount < 5 && raw.length < 500) {
        try {
          const nextPage = await antigravity.listConversations({
            pageSize: 100,
            pageToken: nextToken,
            includeArchived,
          });
          const batch = nextPage.conversations || [];
          if (batch.length === 0) break;
          raw = raw.concat(batch);
          nextToken = nextPage.nextPageToken;
          pageCount += 1;
        } catch {
          // Ignore pagination errors on subsequent pages
          break;
        }
      }
      if (typeof antigravity.resolveProjectIdsFromConversations === 'function') {
        await antigravity.resolveProjectIdsFromConversations(raw);
      }
      const items = raw.map((c) => {
        const pid = c.metadata?.projectId || 'outside-of-project';
        const resolvedName = typeof antigravity.getProjectLabel === 'function'
          ? antigravity.getProjectLabel(pid)
          : null;
        return {
          id: c.id,
          title: c.annotations?.title || c.state?.summary || 'Untitled conversation',
          summary: c.state?.summary || '',
          runState: c.state?.runState || 'RUN_STATE_IDLE',
          updateTime: c.state?.updateTime || c.metadata?.createTime || null,
          createTime: c.metadata?.createTime || null,
          projectId: pid,
          projectName: resolvedName || (pid === 'outside-of-project' ? 'Global' : null),
          pinned: Boolean(c.annotations?.pinned),
          starred: Boolean(c.annotations?.starred),
          archived: Boolean(c.annotations?.archived),
          tags: c.annotations?.tags || [],
        };
      });
      return items;
    }
    return transcripts.listLocalConversationIds().map((local) => {
      const tl = transcripts.readTimeline(local.id);
      const firstUser = tl.timeline.find((t) => t.kind === 'user');
      return {
        id: local.id,
        title: firstUser?.text?.slice(0, 60) || `Session ${local.id.slice(0, 8)}`,
        summary: firstUser?.text || '',
        runState: 'RUN_STATE_IDLE',
        updateTime: local.updatedAt,
        createTime: local.updatedAt,
        projectId: 'outside-of-project',
        pinned: false,
        starred: false,
        archived: false,
        tags: ['local-transcript'],
      };
    });
  }

  const apkDownloadUrl = options.apkDownloadUrl || DEFAULT_APK_DOWNLOAD_URL;
  const getWebAppDir = () => (options.webAppDir !== undefined
    ? (options.webAppDir && fs.existsSync(path.join(options.webAppDir, 'index.html')) ? path.resolve(options.webAppDir) : null)
    : resolveWebAppDir());

  async function buildAdminState({ forceSetupRefresh = false } = {}) {
    const qrPayload = config.buildQrPayload();
    const qrText = JSON.stringify(qrPayload);
    const activePort = server.address()?.port || config.port;
    const primaryHost = qrPayload.hosts?.[0] || '127.0.0.1';
    const webAppUrl = `http://${primaryHost}:${activePort}/app/`;
    const webAppDir = getWebAppDir();
    const [telemetry, setup] = await Promise.all([
      getSystemTelemetry(),
      options.disableSetupChecks
        ? Promise.resolve({
            node: { version: process.versions.node, ok: true },
            python: { available: false, ready: false, hasPillow: false, hasWin32: false, inVenv: false },
            adb: { available: false, connectedCount: 0 },
            firewall: { applicable: false, checked: false, tcpAllowed: true, udpAllowed: true },
            webApp: { built: Boolean(webAppDir), path: '/app/' },
          })
        : getSetupChecks({
            port: activePort,
            discoveryPort: config.discoveryPort,
            pythonCmd: resolvePythonCommand(),
            webAppDir,
            force: forceSetupRefresh,
          }),
    ]);
    return {
      antigravity: antigravity.statusSummary,
      settings: config.publicSettings(),
      pairing: {
        pin: config.pairingPin,
        hosts: qrPayload.hosts,
        qrPayload,
        qrSvg: generateQrSvg(qrText, { sizePx: 240, margin: 4 }),
      },
      appLinks: {
        apkDownloadUrl,
        apkQrSvg: generateQrSvg(apkDownloadUrl, { sizePx: 180, margin: 4 }),
        webAppUrl,
        webAppBuilt: Boolean(webAppDir),
        webAppQrSvg: generateQrSvg(webAppUrl, { sizePx: 180, margin: 4 }),
      },
      setup: {
        ...setup,
        sidecar: {
          connected: antigravity.isConnected,
          sidecarMode: antigravity.isSidecarEnvironment,
        },
        webApp: {
          built: Boolean(webAppDir),
          path: '/app/',
          url: webAppUrl,
        },
      },
      devices: config.listDevices(),
      audit: config.readRecentAudit(30),
      telemetry,
      wsClients: wsClients.size,
      screenStreaming: screenManager.isStreaming,
    };
  }

  function resolveWorkspacePath(projectIdOrPath) {
    const projects = antigravity.listProjects(config.extraWorkspaces);
    const byId = projects.find((p) => p.id === projectIdOrPath);
    if (byId) return byId.path;
    const byPath = projects.find((p) => p.path.toLowerCase() === String(projectIdOrPath || '').toLowerCase());
    if (byPath) return byPath.path;
    throw new Error(`Unknown project workspace: ${projectIdOrPath}`);
  }

  async function executePhoneCommand(device, payload) {
    const mode = payload.mode || (payload.conversationId ? 'continue' : 'new');
    const rawPrompt = String(payload.prompt || '').trim();
    const expandedPrompt = mode === 'shell' ? rawPrompt : expandSlashCommand(rawPrompt);
    const model = normalizeModelId(payload.model || config.defaultModel);
    const projectId = payload.projectId;
    const title = payload.title;
    const attachments = resolveUploadedAttachments(uploadsDir, payload.attachments);

    // Support direct workspace shell command if explicitly prefixed with ! and enabled on PC
    if (mode === 'shell') {
      if (!expandedPrompt) throw new Error('Command prompt cannot be empty.');
      if (!config.allowWorkspaceExec) {
        throw new Error('Remote shell execution is disabled in PC Bridge settings.');
      }
      const cwd = resolveWorkspacePath(projectId);
      const out = await execWorkspaceShellCommand(cwd, expandedPrompt);
      config.appendAudit({
        action: 'shell_exec',
        deviceName: device.name,
        summary: `[${path.basename(cwd)}] ${expandedPrompt}`,
      });
      return { mode: 'shell', cwd, ...out };
    }

    let prompt = expandedPrompt;
    if (!prompt && attachments.length > 0) {
      prompt = attachments.every((a) => a.isImage)
        ? 'Please inspect the attached image(s).'
        : 'Please inspect the attached file(s).';
    }
    if (!prompt) throw new Error('Command prompt cannot be empty.');
    if (attachments.length > 0) {
      prompt = `${prompt}\n\n${formatAttachmentPromptBlock(attachments)}`;
    }

    if (mode === 'new' || !payload.conversationId) {
      const created = await antigravity.createConversation({
        prompt,
        title,
        model,
        projectId,
        tags: ['remote-mobile'],
      });
      const conv = created.conversation || created;
      if (!conv?.id) {
        throw new Error('Antigravity did not return a conversation ID.');
      }
      config.appendAudit({
        action: 'new_conversation',
        deviceName: device.name,
        summary: `(${model}) ${prompt.slice(0, 100)}`,
        conversationId: conv.id,
      });
      broadcastJson({ type: 'command_accepted', mode: 'new', conversation: conv });
      return { mode: 'new', conversation: conv };
    }

    if (!isValidConversationId(payload.conversationId)) {
      throw new Error('Invalid conversationId.');
    }

    const result = await antigravity.sendMessageToConversation(payload.conversationId, prompt, {
      model: payload.model ? normalizeModelId(payload.model) : undefined,
      projectId,
      asUser: true,
    });
    config.appendAudit({
      action: result?.queued ? 'queued_message' : 'send_message',
      deviceName: device.name,
      summary: `[${payload.conversationId.slice(0, 8)}] ${prompt.slice(0, 100)}`,
      conversationId: payload.conversationId,
    });
    broadcastJson({
      type: 'command_accepted',
      mode: 'continue',
      conversationId: payload.conversationId,
      queued: Boolean(result?.queued),
    });
    return { mode: 'continue', conversationId: payload.conversationId, result };
  }

  async function pollUpdatesForClients() {
    if (wsClients.size === 0) return;
    try {
      const convs = await buildConversationsList(false);
      const prevMap = new Map(lastConversationsSnapshot.map((c) => [c.id, c]));
      let listChanged = convs.length !== lastConversationsSnapshot.length;

      for (const conv of convs) {
        const prev = prevMap.get(conv.id);
        if (!prev || prev.runState !== conv.runState || prev.updateTime !== conv.updateTime || prev.title !== conv.title) {
          listChanged = true;
        }
        if (prev && prev.runState === 'RUN_STATE_RUNNING' && conv.runState === 'RUN_STATE_IDLE') {
          broadcastJson({
            type: 'agent_finished',
            conversationId: conv.id,
            title: conv.title,
            runState: conv.runState,
          });
          antigravity.processQueueIfIdle(conv.id, conv.runState).catch(() => {});
        }
      }
      if (listChanged) {
        lastConversationsSnapshot = convs;
        broadcastJson({ type: 'conversations_list', conversations: convs });
      }

      // Stream live transcript deltas for watched conversations
      const subscribedIds = new Set();
      for (const c of wsClients) {
        if (c.meta.watchedConvId) subscribedIds.add(c.meta.watchedConvId);
      }
      for (const convId of subscribedIds) {
        const tl = transcripts.readTimeline(convId);
        const convMeta = convs.find((x) => x.id === convId);
        const prevState = watchedConversations.get(convId);
        const nextKey = `${tl.rawCount}|${tl.updatedAt || ''}|${convMeta?.runState || ''}`;
        if (!prevState || prevState.key !== nextKey) {
          watchedConversations.set(convId, { key: nextKey });
          for (const client of wsClients) {
            if (client.meta.watchedConvId === convId) {
              client.sendJson({
                type: 'transcript_update',
                conversationId: convId,
                runState: convMeta?.runState || 'RUN_STATE_IDLE',
                timeline: tl.timeline,
                latestUsage: tl.latestUsage,
                artifacts: transcripts.listArtifacts(convId),
                queued: antigravity.getQueueFor(convId),
              });
            }
          }
        }
      }
    } catch {
      // Transient polling errors are non-fatal
    }
  }

  function extractBearerToken(req, url) {
    const auth = req.headers.authorization || '';
    if (auth.toLowerCase().startsWith('bearer ')) {
      return auth.slice(7).trim();
    }
    return url.searchParams.get('token') || '';
  }

  const server = http.createServer(async (req, res) => {
    const hostHeader = req.headers.host || '127.0.0.1';
    const url = new URL(req.url || '/', `http://${hostHeader}`);
    const pathname = url.pathname;
    const method = (req.method || 'GET').toUpperCase();

    try {
      // Public health probe (no secrets)
      if (method === 'GET' && pathname === '/api/health') {
        return sendJson(res, 200, {
          ok: true,
          service: 'antigravity-remote',
          version: '1.0.0',
          deviceName: config.deviceName,
          sidecarConnected: antigravity.isConnected,
          sidecarMode: antigravity.isSidecarEnvironment,
          authRequired: true,
        });
      }

      // Pairing endpoint (PIN or QR secret -> Device Bearer Token)
      if (method === 'POST' && pathname === '/api/pair') {
        const body = await readJsonBody(req);
        const ip = req.socket?.remoteAddress || 'unknown';
        const result = config.verifyPairingAttempt(ip, body);
        if (!result.ok) {
          return sendJson(res, result.status || 401, { error: result.error });
        }
        config.appendAudit({
          action: 'device_paired',
          deviceName: result.device.name,
          summary: `${result.device.platform} from ${ip}`,
        });
        return sendJson(res, 200, {
          token: result.token,
          device: result.device,
          host: {
            deviceName: config.deviceName,
            port: config.port,
            sidecarConnected: antigravity.isConnected,
            models: AVAILABLE_MODELS,
            settings: config.publicSettings(),
          },
        });
      }

      // Loopback-only admin dashboard and admin APIs
      if (pathname === '/' || pathname === '/dashboard' || pathname === '/preload.js' || pathname.startsWith('/_admin/')) {
        if (!isLoopbackRemote(req)) {
          return sendJson(res, 403, { error: 'Admin dashboard is restricted to localhost.' });
        }
        if (pathname === '/preload.js') {
          res.writeHead(200, { 'Content-Type': 'application/javascript' });
          return res.end('// standalone loopback mode');
        }
        if (method === 'GET' && (pathname === '/' || pathname === '/dashboard')) {
          const dashboardHtml = fs.readFileSync(DASHBOARD_HTML_PATH, 'utf-8');
          res.writeHead(200, {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-store',
          });
          return res.end(dashboardHtml);
        }
        if (method === 'GET' && pathname === '/_admin/state') {
          const forceSetupRefresh = url.searchParams.get('refresh') === '1';
          return sendJson(res, 200, await buildAdminState({ forceSetupRefresh }));
        }
        if (method === 'POST' && pathname === '/_admin/rotate-pin') {
          config.rotatePairingCredentials();
          return sendJson(res, 200, await buildAdminState());
        }
        if (method === 'POST' && pathname === '/_admin/settings') {
          const body = await readJsonBody(req);
          const updated = config.updateSettings(body);
          screenManager.setEnabled(updated.allowScreenWatch);
          return sendJson(res, 200, { settings: updated });
        }
        if (method === 'POST' && pathname === '/_admin/revoke') {
          const body = await readJsonBody(req);
          const revoked = revokeDeviceById(body?.deviceId);
          return sendJson(res, 200, { revoked });
        }
        if (method === 'POST' && pathname === '/_admin/adb-reverse') {
          const result = await enableAdbReverse(config.port);
          return sendJson(res, 200, result);
        }
      }

      // Optional LAN-accessible Flutter Web Client (/app/) — still requires Bearer token for /api/* and /ws
      if ((method === 'GET' || method === 'HEAD') && pathname === '/app') {
        res.writeHead(302, { Location: '/app/' });
        return res.end();
      }
      if ((method === 'GET' || method === 'HEAD') && pathname.startsWith('/app/')) {
        const webDir = getWebAppDir();
        if (!webDir) {
          const fallbackHtml = buildWebAppNotBuiltHtml(apkDownloadUrl);
          res.writeHead(200, {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-store',
          });
          return method === 'HEAD' ? res.end() : res.end(fallbackHtml);
        }
        let rel = pathname.slice('/app/'.length);
        try {
          rel = decodeURIComponent(rel);
        } catch {
          return sendJson(res, 400, { error: 'Invalid path encoding' });
        }
        if (!rel || rel.endsWith('/')) rel = 'index.html';
        const candidate = path.resolve(webDir, rel);
        if (candidate !== webDir && !candidate.startsWith(webDir + path.sep)) {
          return sendJson(res, 403, { error: 'Path traversal blocked.' });
        }
        let targetFile = candidate;
        if (!fs.existsSync(targetFile) || !fs.statSync(targetFile).isFile()) {
          if (!path.extname(rel)) {
            targetFile = path.join(webDir, 'index.html');
          } else {
            return sendJson(res, 404, { error: 'Not found' });
          }
        }
        const ext = path.extname(targetFile).toLowerCase();
        const baseName = path.basename(targetFile);
        const noCache = baseName === 'index.html' || baseName === 'flutter_bootstrap.js' || baseName === 'flutter_service_worker.js';
        res.writeHead(200, {
          'Content-Type': MIME[ext] || 'application/octet-stream',
          'Cache-Control': noCache ? 'no-cache' : 'public, max-age=3600',
        });
        if (method === 'HEAD') return res.end();
        return fs.createReadStream(targetFile).pipe(res);
      }

      // Everything under /api/* beyond /health and /pair requires paired device Bearer token
      if (pathname.startsWith('/api/')) {
        const token = extractBearerToken(req, url);
        const device = config.authenticateToken(token);
        if (!device) {
          return sendJson(res, 401, { error: 'Unauthorized. Please pair your device first.' });
        }

        if (method === 'GET' && pathname === '/api/bootstrap') {
          const [conversations, telemetry] = await Promise.all([
            buildConversationsList(false),
            getSystemTelemetry(),
          ]);
          return sendJson(res, 200, {
            device,
            antigravity: antigravity.statusSummary,
            settings: config.publicSettings(),
            models: AVAILABLE_MODELS,
            projects: antigravity.listProjects(config.extraWorkspaces),
            conversations,
            telemetry,
            screenConfig: screenManager.currentConfig,
          });
        }

        if (method === 'GET' && pathname === '/api/conversations') {
          const includeArchived = url.searchParams.get('includeArchived') === 'true';
          const conversations = await buildConversationsList(includeArchived);
          return sendJson(res, 200, { conversations });
        }

        if (method === 'POST' && pathname === '/api/uploads') {
          const rawName = url.searchParams.get('name') || req.headers['x-file-name'] || 'upload.bin';
          const buffer = await readBinaryBody(req, MAX_UPLOAD_BYTES);
          const file = saveUploadedFile({
            uploadsDir,
            rawName,
            contentType: req.headers['content-type'],
            buffer,
          });
          config.appendAudit({
            action: 'file_upload',
            deviceName: device.name,
            summary: `${file.name} (${formatByteSize(file.size)})`,
          });
          return sendJson(res, 200, { ok: true, file });
        }

        const uploadMatch = pathname.match(/^\/api\/uploads\/([^/]+)$/);
        if (method === 'GET' && uploadMatch) {
          let decodedName = '';
          try {
            decodedName = decodeURIComponent(uploadMatch[1]);
          } catch {
            return sendJson(res, 400, { error: 'Invalid upload filename' });
          }
          const savedName = path.basename(decodedName);
          if (!savedName || savedName !== decodedName || savedName === '.' || savedName === '..') {
            return sendJson(res, 400, { error: 'Invalid upload filename' });
          }
          const targetPath = path.resolve(uploadsDir, savedName);
          if (!targetPath.startsWith(uploadsDir + path.sep) || !fs.existsSync(targetPath) || !fs.statSync(targetPath).isFile()) {
            return sendJson(res, 404, { error: 'Upload not found' });
          }
          res.writeHead(200, {
            'Content-Type': inferUploadMimeType(savedName),
            'Cache-Control': 'private, max-age=3600',
          });
          return fs.createReadStream(targetPath).pipe(res);
        }

        if (method === 'POST' && pathname === '/api/commands') {
          const body = await readJsonBody(req);
          const out = await executePhoneCommand(device, body);
          return sendJson(res, 200, out);
        }

        const convMatch = pathname.match(/^\/api\/conversations\/([0-9a-f-]{8,})(?:\/(.*))?$/i);
        if (convMatch) {
          const convId = convMatch[1];
          const sub = convMatch[2] || '';
          if (!isValidConversationId(convId)) {
            return sendJson(res, 400, { error: 'Invalid conversation ID' });
          }

          if (method === 'GET' && sub === '') {
            const tl = transcripts.readTimeline(convId);
            let meta = null;
            if (antigravity.isConnected) {
              meta = await antigravity.getConversation(convId).catch(() => null);
            }
            return sendJson(res, 200, {
              conversation: meta,
              timeline: tl.timeline,
              latestUsage: tl.latestUsage,
              updatedAt: tl.updatedAt,
              artifacts: transcripts.listArtifacts(convId),
              queued: antigravity.getQueueFor(convId),
            });
          }

          if (method === 'POST' && sub === 'messages') {
            const body = await readJsonBody(req);
            const out = await executePhoneCommand(device, { ...body, mode: 'continue', conversationId: convId });
            return sendJson(res, 200, out);
          }

          if (method === 'PATCH' && sub === '') {
            const body = await readJsonBody(req);
            const updated = await antigravity.updateConversation(convId, body.annotations || body);
            return sendJson(res, 200, { conversation: updated });
          }

          if (method === 'DELETE' && sub === '') {
            await antigravity.deleteConversation(convId);
            return sendJson(res, 200, { deleted: true });
          }

          if (method === 'GET' && sub === 'artifact') {
            const rel = url.searchParams.get('path') || '';
            const art = transcripts.readArtifact(convId, rel);
            if (!art) return sendJson(res, 404, { error: 'Artifact not found' });
            if (art.isImage) {
              res.writeHead(200, { 'Content-Type': MIME[art.ext] || 'application/octet-stream' });
              return res.end(art.content);
            }
            return sendJson(res, 200, { path: rel, content: art.content });
          }
        }

        if (method === 'GET' && pathname === '/api/projects') {
          if (typeof antigravity.refreshDesktopWorkspacesFromStateDb === 'function') {
            await antigravity.refreshDesktopWorkspacesFromStateDb();
          }
          return sendJson(res, 200, {
            projects: antigravity.listProjects(config.extraWorkspaces),
          });
        }

        if (method === 'POST' && pathname === '/api/projects') {
          const body = await readJsonBody(req);
          config.addExtraWorkspace(body.path);
          return sendJson(res, 200, {
            projects: antigravity.listProjects(config.extraWorkspaces),
          });
        }

        if (method === 'GET' && pathname === '/api/workspace/git') {
          const projectId = url.searchParams.get('projectId') || '';
          const wsPath = resolveWorkspacePath(projectId);
          const git = await inspectGitWorkspace(wsPath);
          return sendJson(res, 200, { workspacePath: wsPath, ...git });
        }

        if (method === 'GET' && pathname === '/api/workspace/diff') {
          const projectId = url.searchParams.get('projectId') || '';
          const filePath = url.searchParams.get('file') || '';
          const wsPath = resolveWorkspacePath(projectId);
          const diff = await getGitDiff(wsPath, filePath);
          return sendJson(res, 200, { workspacePath: wsPath, diff });
        }

        if (method === 'GET' && pathname === '/api/workspace/files') {
          const projectId = url.searchParams.get('projectId') || '';
          const relPath = url.searchParams.get('path') || '';
          const wsPath = resolveWorkspacePath(projectId);
          const entries = listWorkspaceDirectory(wsPath, relPath);
          return sendJson(res, 200, { workspacePath: wsPath, entries });
        }

        if (method === 'GET' && pathname === '/api/workspace/file') {
          const projectId = url.searchParams.get('projectId') || '';
          const relPath = url.searchParams.get('path') || '';
          const wsPath = resolveWorkspacePath(projectId);
          const fileData = readWorkspaceFile(wsPath, relPath);
          return sendJson(res, 200, fileData);
        }

        if (method === 'POST' && pathname === '/api/screen/config') {
          const body = await readJsonBody(req);
          const updated = screenManager.updateConfig(body);
          return sendJson(res, 200, { screenConfig: updated });
        }

        if (method === 'GET' && pathname === '/api/telemetry') {
          return sendJson(res, 200, {
            telemetry: await getSystemTelemetry(),
            antigravity: antigravity.statusSummary,
            hosts: getLanAddresses().map((x) => x.address),
          });
        }

        if (method === 'GET' && pathname === '/api/audit') {
          return sendJson(res, 200, { audit: config.readRecentAudit(60) });
        }
      }

      return sendJson(res, 404, { error: 'Not found' });
    } catch (err) {
      return sendJson(res, err?.statusCode || 500, { error: err?.message || 'Internal server error' });
    }
  });

  server.on('upgrade', (req, socket, head) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    if (url.pathname !== '/ws') {
      socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
      socket.destroy();
      return;
    }
    const authHeader = req.headers.authorization || '';
    const token = authHeader.toLowerCase().startsWith('bearer ')
      ? authHeader.slice(7).trim()
      : (url.searchParams.get('token') || '');
    const device = config.authenticateToken(token);
    if (!device) {
      socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
      socket.destroy();
      return;
    }

    const client = acceptWebSocketUpgrade(req, socket, head, {
      device,
      watchedConvId: null,
      watchingScreen: false,
    });
    if (!client) return;

    wsClients.add(client);
    client.sendJson({
      type: 'welcome',
      device,
      antigravity: antigravity.statusSummary,
      settings: config.publicSettings(),
      screenConfig: screenManager.currentConfig,
    });

    client.on('json', async (msg) => {
      try {
        if (msg.type === 'ping') {
          client.sendJson({ type: 'pong', ts: Date.now() });
          return;
        }
        if (msg.type === 'watch_conversation') {
          const convId = msg.conversationId || null;
          client.meta.watchedConvId = isValidConversationId(convId) ? convId : null;
          if (client.meta.watchedConvId) {
            const tl = transcripts.readTimeline(client.meta.watchedConvId);
            let meta = null;
            if (antigravity.isConnected) {
              meta = await antigravity.getConversation(client.meta.watchedConvId).catch(() => null);
            }
            client.sendJson({
              type: 'transcript_update',
              conversationId: client.meta.watchedConvId,
              runState: meta?.state?.runState || 'RUN_STATE_IDLE',
              timeline: tl.timeline,
              latestUsage: tl.latestUsage,
              artifacts: transcripts.listArtifacts(client.meta.watchedConvId),
              queued: antigravity.getQueueFor(client.meta.watchedConvId),
            });
          }
          return;
        }
        if (msg.type === 'screen_subscribe') {
          const enabled = Boolean(msg.enabled);
          client.meta.watchingScreen = enabled;
          if (enabled && config.allowScreenWatch) {
            if (msg.config) screenManager.updateConfig(msg.config);
            screenManager.addSubscriber(client);
          } else {
            screenManager.removeSubscriber(client);
          }
          client.sendJson({
            type: 'screen_status',
            enabled: enabled && config.allowScreenWatch,
            allowed: config.allowScreenWatch,
            config: screenManager.currentConfig,
          });
          return;
        }
        if (msg.type === 'screen_config') {
          const updated = screenManager.updateConfig(msg.config || msg);
          client.sendJson({ type: 'screen_status', enabled: client.meta.watchingScreen, config: updated });
          return;
        }
        if (msg.type === 'command') {
          const out = await executePhoneCommand(device, msg);
          client.sendJson({ type: 'command_result', requestId: msg.requestId || null, ok: true, ...out });
          await pollUpdatesForClients();
          return;
        }
      } catch (err) {
        client.sendJson({
          type: 'command_result',
          requestId: msg?.requestId || null,
          ok: false,
          error: err?.message || String(err),
        });
      }
    });

    client.on('close', () => {
      wsClients.delete(client);
      screenManager.removeSubscriber(client);
    });
  });

  // Optional official Antigravity Sidecar Aux Pane server
  let sidecarApp = null;
  if (!options.disableSidecar && (options.sidecarSdk || process.env.ANTIGRAVITY_SIDECAR_WEB_PORT)) {
    const sdk = options.sidecarSdk || await tryLoadSidecarSdk();
    if (sdk?.SidecarApp) {
      sidecarApp = new sdk.SidecarApp();
      sidecarApp.page('/', () => DASHBOARD_HTML);
      sidecarApp.api('/_admin/state', () => buildAdminState(), 'GET');
      sidecarApp.api('/_admin/rotate-pin', () => {
        config.rotatePairingCredentials();
        return buildAdminState();
      }, 'POST');
      sidecarApp.api('/_admin/settings', (body) => {
        const updated = config.updateSettings(body || {});
        screenManager.setEnabled(updated.allowScreenWatch);
        return { settings: updated };
      }, 'POST');
      sidecarApp.api('/_admin/revoke', (body) => ({
        revoked: revokeDeviceById(body?.deviceId),
      }), 'POST');
      sidecarApp.api('/_admin/adb-reverse', () => enableAdbReverse(config.port), 'POST');
    }
  }

  return {
    config,
    antigravity,
    transcripts,
    screenManager,
    async start() {
      const listenPort = options.port ?? config.port;
      await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(listenPort, options.host || '0.0.0.0', () => {
          server.removeListener('error', reject);
          resolve();
        });
      });
      if (!options.disableDiscovery) {
        discovery.start();
      }
      if (sidecarApp) {
        await sidecarApp.run();
      }
      convPollTimer = setInterval(() => {
        pollUpdatesForClients();
      }, options.pollIntervalMs || 1200);
      return {
        port: server.address().port,
        sidecarActive: Boolean(sidecarApp),
      };
    },
    async stop() {
      if (convPollTimer) {
        clearInterval(convPollTimer);
        convPollTimer = null;
      }
      discovery.stop();
      screenManager.stop();
      for (const c of wsClients) c.close(1001, 'Server shutting down');
      wsClients.clear();
      if (sidecarApp) await sidecarApp.close();
      await new Promise((resolve) => server.close(() => resolve()));
    },
  };
}

const isEntrypoint = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isEntrypoint) {
  const runtime = await createBridgeRuntime();
  const started = await runtime.start();
  const ips = getLanAddresses().map((x) => `${x.address}:${started.port}`);
  console.log(`[antigravity-remote] Bridge listening on 0.0.0.0:${started.port}`);
  console.log(`[antigravity-remote] LAN URLs: ${ips.join(', ') || '127.0.0.1:' + started.port}`);
  console.log(`[antigravity-remote] Pairing PIN: ${runtime.config.pairingPin}`);
  console.log(`[antigravity-remote] Sidecar Mode: ${runtime.antigravity.isSidecarEnvironment} | LS Connected: ${runtime.antigravity.isConnected}`);

  for (const sig of ['SIGINT', 'SIGTERM']) {
    process.on(sig, async () => {
      await runtime.stop();
      process.exit(0);
    });
  }
}
