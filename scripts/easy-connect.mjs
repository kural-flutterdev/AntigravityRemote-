import { execFile, spawn } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const BRIDGE_DIR = path.join(REPO_ROOT, 'bridge');
const SERVER_JS = path.join(BRIDGE_DIR, 'server.mjs');
const APP_COMPONENT = 'com.antigravity.antigravity_remote/.MainActivity';

const args = new Set(process.argv.slice(2));
const noBrowser = args.has('--no-browser');
const portArg = process.argv.find((a) => a.startsWith('--port='));
const port = Number(portArg ? portArg.split('=')[1] : process.env.ANTIGRAVITY_REMOTE_PORT) || 8787;
const healthUrl = `http://127.0.0.1:${port}/api/health`;
const stateUrl = `http://127.0.0.1:${port}/_admin/state`;
const dashboardUrl = `http://127.0.0.1:${port}/`;

async function getHealth() {
  try {
    const res = await fetch(healthUrl, { signal: AbortSignal.timeout(2000) });
    if (!res.ok) return null;
    return await res.json();
  } catch {
    return null;
  }
}

function openBrowser(url) {
  if (noBrowser) return;
  if (process.platform === 'win32') {
    spawn('cmd', ['/c', 'start', '', url], { detached: true, stdio: 'ignore', windowsHide: true }).unref();
  } else if (process.platform === 'darwin') {
    spawn('open', [url], { detached: true, stdio: 'ignore' }).unref();
  } else {
    spawn('xdg-open', [url], { detached: true, stdio: 'ignore' }).unref();
  }
}

async function setupAdb(pin) {
  try {
    const { stdout } = await execFileAsync('adb', ['devices'], { encoding: 'utf-8', timeout: 3000 });
    const serials = stdout
      .split(/\r?\n/)
      .slice(1)
      .map((l) => l.trim())
      .filter((l) => /\bdevice$/.test(l))
      .map((l) => l.split(/\s+/)[0]);

    if (serials.length === 0) {
      console.log('[ADB] No USB/Wireless ADB device attached (Wi-Fi QR/Discovery still active).');
      return;
    }

    for (const serial of serials) {
      console.log(`[ADB] Tunneling tcp:${port} -> ${serial} ...`);
      await execFileAsync('adb', ['-s', serial, 'reverse', `tcp:${port}`, `tcp:${port}`], { timeout: 3000 });
      const pkg = await execFileAsync('adb', ['-s', serial, 'shell', 'pm', 'list', 'packages', 'com.antigravity.antigravity_remote'], {
        encoding: 'utf-8',
        timeout: 3000,
      }).catch(() => ({ stdout: '' }));
      if (pkg.stdout.includes('com.antigravity.antigravity_remote')) {
        console.log(`[ADB] Launching Antigravity Remote on ${serial} ...`);
        await execFileAsync('adb', ['-s', serial, 'shell', 'am', 'start', '-n', APP_COMPONENT], { timeout: 3000 }).catch(() => {});
      }
    }
    console.log(`      On your phone: tap 'USB ADB' (127.0.0.1:${port}) and enter PIN ${pin}`);
  } catch {
    console.log("[ADB] 'adb' not found in PATH (Wi-Fi QR/Discovery still active).");
  }
}

async function main() {
  console.log('\n==========================================');
  console.log('   ANTIGRAVITY REMOTE - EASY CONNECT      ');
  console.log('==========================================\n');

  let health = await getHealth();
  if (!health?.ok) {
    console.log(`[!] Sidecar on port ${port} is not responding. Starting standalone bridge...`);
    const child = spawn(process.execPath, [SERVER_JS], {
      cwd: BRIDGE_DIR,
      env: { ...process.env, ANTIGRAVITY_REMOTE_PORT: String(port) },
      detached: true,
      stdio: 'ignore',
      windowsHide: true,
    });
    child.unref();

    for (let i = 0; i < 12; i += 1) {
      await new Promise((r) => setTimeout(r, 500));
      health = await getHealth();
      if (health?.ok) break;
    }
  }

  if (!health?.ok) {
    console.error(`[X] Could not reach or start Antigravity Remote Bridge on port ${port}.`);
    process.exit(1);
  }

  const stateRes = await fetch(stateUrl, { signal: AbortSignal.timeout(3000) });
  const state = await stateRes.json();
  const pin = state?.pairing?.pin || '------';
  const hosts = (state?.pairing?.hosts || []).map((ip) => `${ip}:${port}`).join('  |  ') || `127.0.0.1:${port}`;

  console.log(`Bridge Status   : ${state?.antigravity?.connected ? 'SIDECAR ACTIVE (Live Antigravity Control)' : 'STANDALONE MODE (Open Antigravity App for full control)'}`);
  console.log(`Pairing PIN     : ${pin}`);
  console.log(`Wi-Fi Endpoints : ${hosts}\n`);

  await setupAdb(pin);

  if (!noBrowser) {
    console.log(`\nOpening Pairing QR Dashboard at ${dashboardUrl} ...`);
    openBrowser(dashboardUrl);
  }
}

main().catch((err) => {
  console.error(`[X] Easy Connect failed: ${err?.message || err}`);
  process.exit(1);
});
