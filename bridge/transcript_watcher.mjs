import fs from 'node:fs';
import path from 'node:path';
import { resolveAppDataDir } from './config.mjs';

const ID_RE = /^[0-9a-f-]{8,}$/i;

export function isValidConversationId(id) {
  return typeof id === 'string' && ID_RE.test(id);
}

export function extractUserRequestText(rawContent) {
  if (typeof rawContent !== 'string') return '';
  const match = rawContent.match(/<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/);
  if (match) return match[1].trim();
  return rawContent.trim();
}

export function parseTranscriptLines(rawText) {
  const lines = String(rawText || '').split(/\r?\n/);
  const rawSteps = [];
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    try {
      rawSteps.push(JSON.parse(trimmed));
    } catch {
      // Partial trailing line during active write; ignore cleanly
    }
  }
  return buildTimelineFromSteps(rawSteps);
}

export function buildTimelineFromSteps(rawSteps) {
  const timeline = [];
  let pendingToolCalls = [];
  let latestUsage = null;

  for (const step of rawSteps) {
    const stepIndex = Number(step.step_index ?? timeline.length);
    const createdAt = step.created_at || null;
    const status = step.status || 'DONE';
    const type = step.type || 'GENERIC';

    if (step.input_tokens || step.output_tokens) {
      latestUsage = {
        inputTokens: Number(step.input_tokens || 0),
        outputTokens: Number(step.output_tokens || 0),
        cacheReadTokens: Number(step.cache_read_tokens || 0),
      };
    }

    if (type === 'USER_INPUT' || step.source === 'USER_EXPLICIT') {
      pendingToolCalls = [];
      timeline.push({
        id: `step-${stepIndex}-user`,
        stepIndex,
        kind: 'user',
        status,
        createdAt,
        text: extractUserRequestText(step.content || ''),
      });
      continue;
    }

    if (type === 'ERROR_MESSAGE') {
      timeline.push({
        id: `step-${stepIndex}-err`,
        stepIndex,
        kind: 'error',
        status,
        createdAt,
        text: step.error || step.content || 'Unknown error',
      });
      continue;
    }

    if (type === 'SYSTEM_MESSAGE' || step.source === 'SYSTEM') {
      timeline.push({
        id: `step-${stepIndex}-sys`,
        stepIndex,
        kind: 'system',
        status,
        createdAt,
        text: String(step.content || '').slice(0, 2000),
      });
      continue;
    }

    if (type === 'PLANNER_RESPONSE') {
      if (step.thinking && String(step.thinking).trim()) {
        timeline.push({
          id: `step-${stepIndex}-think`,
          stepIndex,
          kind: 'thought',
          status,
          createdAt,
          model: step.model || null,
          text: String(step.thinking).trim(),
        });
      }

      const calls = Array.isArray(step.tool_calls) ? step.tool_calls : [];
      if (calls.length > 0) {
        pendingToolCalls = calls.map((tc, idx) => {
          const item = {
            id: `step-${stepIndex}-tool-${idx}`,
            stepIndex,
            kind: 'tool',
            name: tc?.name || 'tool',
            args: tc?.args || {},
            status: 'RUNNING',
            createdAt,
            output: null,
          };
          timeline.push(item);
          return item;
        });
      }

      if (step.content && String(step.content).trim()) {
        timeline.push({
          id: `step-${stepIndex}-assistant`,
          stepIndex,
          kind: 'assistant',
          status,
          createdAt,
          model: step.model || null,
          text: String(step.content),
          usage: latestUsage,
        });
      }
      continue;
    }

    if (type === 'GENERIC') {
      if (pendingToolCalls.length > 0) {
        const target = pendingToolCalls.shift();
        target.status = status;
        const rawOut = String(step.content || '');
        const maxToolOut = 16000;
        target.output = rawOut.length > maxToolOut
          ? `${rawOut.slice(0, maxToolOut)}\n... [truncated ${rawOut.length - maxToolOut} chars]`
          : rawOut;
        target.completedAt = createdAt;
      } else if (step.content) {
        timeline.push({
          id: `step-${stepIndex}-generic`,
          stepIndex,
          kind: 'system',
          status,
          createdAt,
          text: String(step.content).slice(0, 3000),
        });
      }
    }
  }

  return {
    timeline,
    rawCount: rawSteps.length,
    latestUsage,
  };
}

export class TranscriptStore {
  #appDataDir;
  #cache = new Map(); // convId -> { mtimeMs, size, parsed }

  constructor(appDataDir = resolveAppDataDir()) {
    this.#appDataDir = appDataDir;
  }

  get appDataDir() {
    return this.#appDataDir;
  }

  brainDir(conversationId) {
    if (!isValidConversationId(conversationId)) return null;
    const root = path.resolve(this.#appDataDir, 'brain');
    const dir = path.resolve(root, conversationId);
    if (!dir.startsWith(root + path.sep)) return null;
    return dir;
  }

  transcriptPath(conversationId) {
    const dir = this.brainDir(conversationId);
    if (!dir) return null;
    return path.join(dir, '.system_generated', 'logs', 'transcript.jsonl');
  }

  readTimeline(conversationId) {
    const tPath = this.transcriptPath(conversationId);
    if (!tPath || !fs.existsSync(tPath)) {
      return { exists: false, timeline: [], rawCount: 0, latestUsage: null, updatedAt: null };
    }
    const stat = fs.statSync(tPath);
    const cached = this.#cache.get(conversationId);
    if (cached && cached.mtimeMs === stat.mtimeMs && cached.size === stat.size) {
      return cached.parsed;
    }
    const rawText = fs.readFileSync(tPath, 'utf-8');
    const parsed = {
      exists: true,
      updatedAt: stat.mtime.toISOString(),
      ...parseTranscriptLines(rawText),
    };
    this.#cache.set(conversationId, { mtimeMs: stat.mtimeMs, size: stat.size, parsed });
    if (this.#cache.size > 40) {
      this.#cache.delete(this.#cache.keys().next().value);
    }
    return parsed;
  }

  listLocalConversationIds() {
    const brainRoot = path.join(this.#appDataDir, 'brain');
    if (!fs.existsSync(brainRoot)) return [];
    const results = [];
    for (const entry of fs.readdirSync(brainRoot, { withFileTypes: true })) {
      if (!entry.isDirectory() || !isValidConversationId(entry.name)) continue;
      const tPath = this.transcriptPath(entry.name);
      if (tPath && fs.existsSync(tPath)) {
        const stat = fs.statSync(tPath);
        results.push({ id: entry.name, mtimeMs: stat.mtimeMs, updatedAt: stat.mtime.toISOString() });
      }
    }
    results.sort((a, b) => b.mtimeMs - a.mtimeMs);
    return results;
  }

  listArtifacts(conversationId) {
    const dir = this.brainDir(conversationId);
    if (!dir || !fs.existsSync(dir)) return [];
    const artifacts = [];
    const walk = (currentDir, relPrefix = '') => {
      for (const entry of fs.readdirSync(currentDir, { withFileTypes: true })) {
        if (entry.name.startsWith('.system_generated')) continue;
        const abs = path.join(currentDir, entry.name);
        const rel = relPrefix ? `${relPrefix}/${entry.name}` : entry.name;
        if (entry.isDirectory()) {
          if (rel.split('/').length <= 2) walk(abs, rel);
          continue;
        }
        const ext = path.extname(entry.name).toLowerCase();
        if (!['.md', '.txt', '.json', '.png', '.jpg', '.jpeg', '.webp', '.html'].includes(ext)) continue;
        const stat = fs.statSync(abs);
        artifacts.push({
          name: entry.name,
          relPath: rel,
          size: stat.size,
          updatedAt: stat.mtime.toISOString(),
          isImage: ['.png', '.jpg', '.jpeg', '.webp'].includes(ext),
        });
      }
    };
    walk(dir);
    artifacts.sort((a, b) => Date.parse(b.updatedAt) - Date.parse(a.updatedAt));
    return artifacts;
  }

  readArtifact(conversationId, relPath) {
    const dir = this.brainDir(conversationId);
    if (!dir || typeof relPath !== 'string' || !relPath || relPath.includes('..')) return null;
    const resolved = path.resolve(dir, relPath);
    if (!resolved.startsWith(dir + path.sep) || !fs.existsSync(resolved)) return null;
    const stat = fs.statSync(resolved);
    if (!stat.isFile() || stat.size > 4 * 1024 * 1024) return null;
    const ext = path.extname(resolved).toLowerCase();
    const isImage = ['.png', '.jpg', '.jpeg', '.webp'].includes(ext);
    return {
      ext,
      isImage,
      content: isImage ? fs.readFileSync(resolved) : fs.readFileSync(resolved, 'utf-8'),
    };
  }
}
