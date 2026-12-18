import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { ConfigStore } from '../config.mjs';
import { generateQrMatrix, generateQrSvg } from '../qr_svg.mjs';
import { createBridgeRuntime } from '../server.mjs';
import { TranscriptStore, extractUserRequestText, parseTranscriptLines } from '../transcript_watcher.mjs';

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

    // 5. Authenticated bootstrap returns conversations & models
    const boot = await fetch(`${baseUrl}/api/bootstrap`, {
      headers: { Authorization: `Bearer ${pairData.token}` },
    }).then((r) => r.json());
    assert.equal(boot.conversations.length, 1);
    assert.equal(boot.conversations[0].id, convId);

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
      model: 'pro',
    }));

    await new Promise((r) => setTimeout(r, 250));
    assert.ok(wsMessages.some((m) => m.type === 'transcript_update' && m.timeline.length === 1));
    assert.ok(wsMessages.some((m) => m.type === 'command_result' && m.requestId === 'req-1' && m.ok === true));
    assert.equal(sentCalls[0].kind, 'continue');
    assert.equal(sentCalls[0].message, 'Run flutter test now');

    ws.close();
  } finally {
    if (pairedDeviceId) config.revokeDevice(pairedDeviceId);
    await runtime.stop();
    fs.rmSync(tmpApp, { recursive: true, force: true });
  }
});
