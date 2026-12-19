import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline/promises';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const BRIDGE_DIR = path.join(REPO_ROOT, 'bridge');
const MOBILE_DIR = path.join(REPO_ROOT, 'mobile_app');
const VENV_DIR = path.join(BRIDGE_DIR, '.venv');
const REQUIREMENTS_TXT = path.join(BRIDGE_DIR, 'requirements.txt');
const INSTALL_PLUGIN_SCRIPT = path.join(__dirname, 'install-sidecar-plugin.mjs');
const FIREWALL_SCRIPT = path.join(__dirname, 'allow-firewall.ps1');
const SHORTCUT_SCRIPT = path.join(__dirname, 'create-desktop-shortcut.ps1');
const EASY_CONNECT_SCRIPT = path.join(__dirname, 'easy-connect.mjs');

const args = new Set(process.argv.slice(2));
const port = Number(process.env.ANTIGRAVITY_REMOTE_PORT) || 8787;
const discoveryPort = Number(process.env.ANTIGRAVITY_REMOTE_DISCOVERY_PORT) || 8788;

const checkOnly = args.has('--check');
const assumeYes = args.has('--yes') || args.has('-y');
const skipPython = args.has('--skip-python');
const skipFirewall = args.has('--skip-firewall');
const allowFirewallFlag = args.has('--allow-firewall');
const skipShortcut = args.has('--skip-shortcut');
const buildWebFlag = args.has('--build-web');
const noLaunch = args.has('--no-launch');
const showHelp = args.has('--help') || args.has('-h');

if (showHelp) {
  console.log(`
Antigravity Remote — Unified Setup

Usage:
  node scripts/setup.mjs [options]

Options:
  --check           Print environment & readiness checks without making changes
  --yes, -y         Accept default options non-interactively (venv, plugin, shortcut)
  --skip-python     Skip creating bridge/.venv and installing screen-stream deps
  --skip-firewall   Skip Windows Firewall rule check/setup
  --allow-firewall  Trigger Windows Firewall rule setup without prompting (UAC)
  --skip-shortcut   Skip creating the Windows Desktop shortcut
  --build-web       Build Flutter Web app into mobile_app/build/web (served at /app/)
  --no-launch       Do not launch Easy Connect after setup finishes
  --help, -h        Show this help text
`);
  process.exit(0);
}

const IS_WIN = process.platform === 'win32';
const VENV_PYTHON = IS_WIN
  ? path.join(VENV_DIR, 'Scripts', 'python.exe')
  : path.join(VENV_DIR, 'bin', 'python');

function runCommand(cmd, cmdArgs, opts = {}) {
  const needsShell = IS_WIN && opts.shell === true;
  return spawnSync(cmd, cmdArgs, {
    stdio: opts.stdio || 'inherit',
    cwd: opts.cwd || REPO_ROOT,
    encoding: 'utf-8',
    shell: needsShell,
    windowsHide: Boolean(opts.windowsHide),
    timeout: opts.timeout,
  });
}

function probePythonCandidate(cmd) {
  const probe = [
    'import json, sys',
    'def has(m):',
    '    try:',
    '        __import__(m); return True',
    '    except Exception:',
    '        return False',
    'print(json.dumps({"version": f"{sys.version_info[0]}.{sys.version_info[1]}.{sys.version_info[2]}", "hasPillow": has("PIL"), "hasWin32": has("win32gui"), "hasPsutil": has("psutil")}))',
  ].join('\n');
  try {
    const res = spawnSync(cmd, ['-c', probe], {
      encoding: 'utf-8',
      timeout: 4000,
      windowsHide: true,
    });
    if (res.status !== 0 || !res.stdout) return null;
    const parsed = JSON.parse(res.stdout.trim());
    return {
      command: cmd,
      version: parsed.version,
      hasPillow: Boolean(parsed.hasPillow),
      hasWin32: Boolean(parsed.hasWin32),
      hasPsutil: Boolean(parsed.hasPsutil),
      ready: IS_WIN ? Boolean(parsed.hasPillow && parsed.hasWin32) : Boolean(parsed.hasPillow),
    };
  } catch {
    return null;
  }
}

function detectPython() {
  const candidates = [
    process.env.ANTIGRAVITY_REMOTE_PYTHON,
    fs.existsSync(VENV_PYTHON) ? VENV_PYTHON : null,
    IS_WIN ? 'python' : 'python3',
    IS_WIN ? 'py' : 'python',
  ].filter(Boolean);

  let fallback = null;
  for (const cmd of candidates) {
    const info = probePythonCandidate(cmd);
    if (!info) continue;
    if (info.ready) return info;
    if (!fallback) fallback = info;
  }
  return fallback;
}

function detectAdb() {
  try {
    const stdout = execFileSync('adb', ['devices'], {
      encoding: 'utf-8',
      timeout: 8000,
      windowsHide: true,
    });
    const devices = stdout
      .split(/\r?\n/)
      .slice(1)
      .map((l) => l.trim())
      .filter((l) => /\bdevice$/.test(l)).length;
    return { available: true, devices };
  } catch {
    return { available: false, devices: 0 };
  }
}

function detectFlutter() {
  try {
    const res = spawnSync('flutter', ['--version'], {
      encoding: 'utf-8',
      timeout: 8000,
      shell: IS_WIN,
      windowsHide: true,
    });
    if (res.status !== 0) return { available: false, version: null };
    const firstLine = (res.stdout || '').split(/\r?\n/).find(Boolean) || '';
    const match = firstLine.match(/Flutter\s+([^\s•]+)/);
    return { available: true, version: match ? match[1] : 'installed' };
  } catch {
    return { available: false, version: null };
  }
}

function detectWindowsFirewall() {
  if (!IS_WIN) return { applicable: false, checked: false, tcpAllowed: true, udpAllowed: true };
  const ps = [
    '$tcp = $false; $udp = $false',
    `try {`,
    `  if (Get-NetFirewallRule -DisplayName "Antigravity Remote Bridge (TCP ${port})" -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' }) { $tcp = $true }`,
    `  if (Get-NetFirewallRule -DisplayName "Antigravity Remote Discovery (UDP ${discoveryPort})" -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' }) { $udp = $true }`,
    `  [pscustomobject]@{ checked = $true; tcpAllowed = $tcp; udpAllowed = $udp } | ConvertTo-Json -Compress`,
    `} catch {`,
    `  [pscustomobject]@{ checked = $false; tcpAllowed = $false; udpAllowed = $false } | ConvertTo-Json -Compress`,
    `}`,
  ].join('; ');
  try {
    const res = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], {
      encoding: 'utf-8',
      timeout: 5000,
      windowsHide: true,
    });
    if (res.status !== 0 || !res.stdout) {
      return { applicable: true, checked: false, tcpAllowed: false, udpAllowed: false };
    }
    const parsed = JSON.parse(res.stdout.trim());
    return {
      applicable: true,
      checked: Boolean(parsed.checked),
      tcpAllowed: Boolean(parsed.tcpAllowed),
      udpAllowed: Boolean(parsed.udpAllowed),
    };
  } catch {
    return { applicable: true, checked: false, tcpAllowed: false, udpAllowed: false };
  }
}

function printStatus(checks) {
  const nodeOk = checks.nodeMajor >= 22;
  console.log(`${nodeOk ? '[OK]' : '[X] '} Node.js          : v${checks.nodeVersion}${nodeOk ? '' : ' (Node.js 22+ required!)'}`);
  if (checks.python?.ready) {
    console.log(`[OK] Python Screen    : ${checks.python.version} (${checks.python.command}) — deps ready`);
  } else if (checks.python) {
    console.log(`[--] Python Screen    : ${checks.python.version} (${checks.python.command}) — missing pillow${IS_WIN ? '/pywin32' : ''} (optional)`);
  } else {
    console.log('[--] Python Screen    : not found (optional — live PC screen watch disabled)');
  }
  console.log(`${checks.adb.available ? '[OK]' : '[--]'} Android ADB      : ${checks.adb.available ? `available (${checks.adb.devices} device(s) connected)` : 'not in PATH (optional — USB mode disabled)'}`);
  console.log(`${checks.flutter.available ? '[OK]' : '[--]'} Flutter SDK      : ${checks.flutter.available ? checks.flutter.version : 'not in PATH (optional — use prebuilt APK)'}`);
  if (checks.webBuilt) {
    console.log('[OK] Browser Web App  : built (served at /app/)');
  } else {
    console.log('[--] Browser Web App  : not built yet (optional — run with --build-web)');
  }
  if (checks.firewall.applicable) {
    if (!checks.firewall.checked) {
      console.log('[--] Windows Firewall : could not query rules');
    } else if (checks.firewall.tcpAllowed && checks.firewall.udpAllowed) {
      console.log(`[OK] Windows Firewall : TCP ${port} & UDP ${discoveryPort} allowed`);
    } else {
      console.log(`[--] Windows Firewall : missing rule(s) for TCP ${port} / UDP ${discoveryPort} (needed for Wi-Fi pairing)`);
    }
  }
}

async function askYesNo(rl, question, defaultYes = true) {
  if (!rl) return defaultYes;
  const hint = defaultYes ? '[Y/n]' : '[y/N]';
  const answer = (await rl.question(`${question} ${hint} `)).trim().toLowerCase();
  if (!answer) return defaultYes;
  return answer === 'y' || answer === 'yes';
}

async function main() {
  console.log('\n==========================================');
  console.log('     ANTIGRAVITY REMOTE — QUICK SETUP     ');
  console.log('==========================================\n');

  const nodeVersion = process.versions.node;
  const nodeMajor = Number(nodeVersion.split('.')[0]) || 0;
  const checks = {
    nodeVersion,
    nodeMajor,
    python: detectPython(),
    adb: detectAdb(),
    flutter: detectFlutter(),
    firewall: detectWindowsFirewall(),
    webBuilt:
      fs.existsSync(path.join(BRIDGE_DIR, 'public', 'app', 'index.html')) ||
      fs.existsSync(path.join(MOBILE_DIR, 'build', 'web', 'index.html')),
  };

  printStatus(checks);

  if (nodeMajor < 22) {
    console.error('\n[X] Please install Node.js 22+ from https://nodejs.org/ and rerun setup.');
    process.exit(1);
  }

  if (checkOnly) {
    console.log('\n[OK] Check complete (no changes made).');
    return;
  }

  const interactive = process.stdin.isTTY && !assumeYes;
  const rl = interactive ? readline.createInterface({ input: process.stdin, output: process.stdout }) : null;

  try {
    console.log('');

    // 1. Optional Python venv for live screen streaming
    if (!skipPython && checks.python && !checks.python.ready) {
      const doPython = assumeYes || await askYesNo(rl, 'Set up local bridge/.venv for live PC screen streaming?', true);
      if (doPython) {
        console.log('\n[1/4] Setting up Python virtual environment in bridge/.venv ...');
        if (!fs.existsSync(VENV_PYTHON)) {
          const venvRes = runCommand(checks.python.command, ['-m', 'venv', VENV_DIR]);
          if (venvRes.status !== 0) {
            console.warn('[!] Could not create bridge/.venv. Skipping Python screen-stream setup.');
          }
        }
        if (fs.existsSync(VENV_PYTHON)) {
          const pipRes = spawnSync(VENV_PYTHON, ['-m', 'pip', 'install', '-r', REQUIREMENTS_TXT], {
            stdio: 'inherit',
            cwd: BRIDGE_DIR,
          });
          if (pipRes.status === 0) {
            console.log('[OK] Screen streaming dependencies installed in bridge/.venv');
          } else {
            console.warn('[!] pip install failed. Live screen streaming will remain optional.');
          }
        }
      }
    } else if (checks.python?.ready) {
      console.log('[1/4] Python screen streaming dependencies already ready.');
    }

    // 2. Register Antigravity Sidecar plugin
    console.log('\n[2/4] Registering Antigravity Remote Sidecar plugin ...');
    const pluginRes = spawnSync(process.execPath, [INSTALL_PLUGIN_SCRIPT], { stdio: 'inherit' });
    if (pluginRes.status !== 0) {
      console.warn('[!] Sidecar plugin install returned non-zero status.');
    }

    // 3. Optional Windows Firewall rules (Wi-Fi pairing)
    if (IS_WIN && !skipFirewall && !(checks.firewall.checked && checks.firewall.tcpAllowed && checks.firewall.udpAllowed)) {
      const doFw = allowFirewallFlag || (interactive && await askYesNo(rl, `Allow TCP ${port} & UDP ${discoveryPort} in Windows Firewall for Wi-Fi pairing (UAC prompt)?`, true));
      if (doFw) {
        console.log('\n[3/4] Requesting elevation to add Windows Firewall rules ...');
        const fwCmd = `Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','${FIREWALL_SCRIPT.replace(/'/g, "''")}','-Port','${port}','-DiscoveryPort','${discoveryPort}'`;
        const fwRes = spawnSync('powershell.exe', ['-NoProfile', '-Command', fwCmd], { stdio: 'inherit' });
        if (fwRes.status !== 0) {
          console.warn(`[!] Firewall rule setup was cancelled or failed. Run manually as Admin: .\\scripts\\allow-firewall.ps1`);
        }
      } else if (!interactive) {
        console.log(`\n[3/4] Tip (Windows Wi-Fi): Run in Admin PowerShell: .\\scripts\\allow-firewall.ps1`);
      }
    }

    // 4. Optional Desktop shortcut (Windows)
    if (IS_WIN && !skipShortcut && fs.existsSync(SHORTCUT_SCRIPT)) {
      const doShortcut = assumeYes || await askYesNo(rl, 'Create "Antigravity Remote" shortcut on your Windows Desktop?', true);
      if (doShortcut) {
        console.log('\n[4/4] Creating Desktop shortcut ...');
        spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SHORTCUT_SCRIPT], {
          stdio: 'inherit',
        });
      }
    }

    // 5. Optional Flutter Web build (zero-install browser app served at /app/)
    if (checks.flutter.available && (buildWebFlag || (!assumeYes && interactive && !checks.webBuilt))) {
      const doWeb = buildWebFlag || await askYesNo(rl, 'Build the zero-install Browser Web App (served at /app/ for Android & iOS)?', false);
      if (doWeb) {
        console.log('\n[+] Building Flutter Web App (--base-href /app/) ...');
        const pubRes = runCommand('flutter', ['pub', 'get'], { cwd: MOBILE_DIR, shell: true });
        if (pubRes.status === 0) {
          const buildRes = runCommand('flutter', ['build', 'web', '--base-href', '/app/'], { cwd: MOBILE_DIR, shell: true });
          if (buildRes.status === 0) {
            console.log('[OK] Browser Web App built! Phones can open http://<PC-IP>:' + port + '/app/');
          } else {
            console.warn('[!] Flutter web build failed. You can still use the Android APK.');
          }
        }
      }
    } else if (buildWebFlag && !checks.flutter.available) {
      console.warn('\n[!] --build-web requested, but Flutter SDK was not found in PATH.');
    }

    console.log('\n==========================================');
    console.log('   SETUP COMPLETE!');
    console.log('==========================================');
    console.log('Next steps:');
    console.log('  1. Restart or reload Antigravity Desktop App to activate "Remote Bridge".');
    console.log('  2. Install the app on Android (releases/AntigravityRemote.apk) OR open /app/ in your phone browser if built.');
    console.log('  3. Scan the Pairing QR code in the Remote Bridge pane or http://127.0.0.1:' + port + '/.\n');

    if (!noLaunch) {
      const doLaunch = assumeYes || await askYesNo(rl, 'Launch Easy Connect now?', true);
      if (doLaunch) {
        spawnSync(process.execPath, [EASY_CONNECT_SCRIPT], { stdio: 'inherit' });
      }
    }
  } finally {
    rl?.close();
  }
}

main().catch((err) => {
  console.error(`[X] Setup failed: ${err?.message || err}`);
  process.exit(1);
});
