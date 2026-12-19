import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export async function runGit(cwd, args, timeout = 8000) {
  const { stdout, stderr } = await execFileAsync('git', args, {
    cwd,
    encoding: 'utf-8',
    timeout,
    maxBuffer: 2 * 1024 * 1024,
    windowsHide: true,
  });
  return { stdout: stdout || '', stderr: stderr || '' };
}

export async function inspectGitWorkspace(workspacePath) {
  const resolved = path.resolve(String(workspacePath || ''));
  if (!resolved || !fs.existsSync(resolved)) {
    throw new Error('Workspace path does not exist.');
  }
  try {
    const [branchRes, statusRes, logRes] = await Promise.all([
      runGit(resolved, ['rev-parse', '--abbrev-ref', 'HEAD']).catch(() => ({ stdout: '' })),
      runGit(resolved, ['status', '--short']).catch(() => ({ stdout: '' })),
      runGit(resolved, ['log', '-n', '5', '--oneline']).catch(() => ({ stdout: '' })),
    ]);
    const files = statusRes.stdout
      .split(/\r?\n/)
      .filter(Boolean)
      .map((line) => ({
        code: line.slice(0, 2),
        path: line.slice(3).trim(),
      }));
    return {
      isGitRepo: Boolean(branchRes.stdout.trim()),
      branch: branchRes.stdout.trim() || null,
      changedCount: files.length,
      changes: files.slice(0, 120),
      recentCommits: logRes.stdout.split(/\r?\n/).filter(Boolean),
    };
  } catch {
    return {
      isGitRepo: false,
      branch: null,
      changedCount: 0,
      changes: [],
      recentCommits: [],
    };
  }
}

export async function getGitDiff(workspacePath, filePath = '') {
  const resolved = path.resolve(String(workspacePath || ''));
  if (!resolved || !fs.existsSync(resolved)) {
    throw new Error('Workspace path does not exist.');
  }
  const args = ['diff', '--no-color'];
  if (filePath) {
    const target = path.resolve(resolved, filePath);
    if (!target.startsWith(resolved + path.sep) && target !== resolved) {
      throw new Error('Invalid file path outside workspace.');
    }
    args.push('--', filePath);
  }
  const { stdout } = await runGit(resolved, args);
  return stdout.slice(0, 120_000);
}

export function listWorkspaceDirectory(workspacePath, relPath = '') {
  const root = path.resolve(String(workspacePath || ''));
  const target = relPath ? path.resolve(root, relPath) : root;
  if (target !== root && !target.startsWith(root + path.sep)) {
    throw new Error('Path traversal blocked.');
  }
  if (!fs.existsSync(target)) throw new Error('Directory not found.');
  const entries = fs.readdirSync(target, { withFileTypes: true })
    .filter((e) => !['node_modules', '.git', '.dart_tool', 'build'].includes(e.name))
    .map((e) => {
      const full = path.join(target, e.name);
      let size = 0;
      let mtime = null;
      try {
        const st = fs.statSync(full);
        size = st.size;
        mtime = st.mtime.toISOString();
      } catch {
        // Ignore stat failures on locked files
      }
      return {
        name: e.name,
        relPath: path.relative(root, full).replace(/\\/g, '/'),
        isDirectory: e.isDirectory(),
        size,
        updatedAt: mtime,
      };
    });
  entries.sort((a, b) => {
    if (a.isDirectory !== b.isDirectory) return a.isDirectory ? -1 : 1;
    return a.name.localeCompare(b.name);
  });
  return entries.slice(0, 200);
}

export function readWorkspaceFile(workspacePath, relPath) {
  const root = path.resolve(String(workspacePath || ''));
  const target = path.resolve(root, String(relPath || ''));
  if (!target.startsWith(root + path.sep)) {
    throw new Error('Path traversal blocked.');
  }
  if (!fs.existsSync(target) || !fs.statSync(target).isFile()) {
    throw new Error('File not found.');
  }
  const stat = fs.statSync(target);
  if (stat.size > 512 * 1024) {
    throw new Error('File too large for mobile preview (>512 KB).');
  }
  return {
    relPath: path.relative(root, target).replace(/\\/g, '/'),
    size: stat.size,
    content: fs.readFileSync(target, 'utf-8'),
  };
}

export async function getSystemTelemetry() {
  const totalMem = os.totalmem();
  const freeMem = os.freemem();
  const usedMem = totalMem - freeMem;
  const cpus = os.cpus();

  let adbDevices = [];
  try {
    const { stdout } = await execFileAsync('adb', ['devices', '-l'], {
      encoding: 'utf-8',
      timeout: 3000,
      windowsHide: true,
    });
    adbDevices = stdout
      .split(/\r?\n/)
      .slice(1)
      .map((l) => l.trim())
      .filter((l) => l && !l.startsWith('*'))
      .map((line) => {
        const parts = line.split(/\s+/);
        return { serial: parts[0], state: parts[1] || 'unknown', details: parts.slice(2).join(' ') };
      });
  } catch {
    adbDevices = [];
  }

  return {
    hostname: os.hostname(),
    platform: `${os.platform()} ${os.release()}`,
    arch: os.arch(),
    uptimeSec: Math.floor(os.uptime()),
    cpuModel: cpus[0]?.model || 'CPU',
    cpuCores: cpus.length,
    memoryUsedMb: Math.round(usedMem / (1024 * 1024)),
    memoryTotalMb: Math.round(totalMem / (1024 * 1024)),
    memoryPercent: Math.round((usedMem / totalMem) * 100),
    adbDevices,
  };
}

export async function enableAdbReverse(port) {
  const { stdout, stderr } = await execFileAsync('adb', ['reverse', `tcp:${port}`, `tcp:${port}`], {
    encoding: 'utf-8',
    timeout: 5000,
    windowsHide: true,
  });
  return { ok: true, output: (stdout || stderr || 'ok').trim() };
}

let cachedSetupChecks = null;
let cachedSetupChecksAt = 0;
let cachedSetupCacheKey = '';
const SETUP_CACHE_TTL_MS = 25_000;

async function probePython(pythonCandidates) {
  const probeScript = [
    'import json, sys',
    'def has(m):',
    '    try:',
    '        __import__(m); return True',
    '    except Exception:',
    '        return False',
    'print(json.dumps({"version": f"{sys.version_info[0]}.{sys.version_info[1]}.{sys.version_info[2]}", "executable": sys.executable, "hasPillow": has("PIL"), "hasPsutil": has("psutil"), "hasWin32": has("win32gui"), "inVenv": sys.prefix != getattr(sys, "base_prefix", sys.prefix)}))',
  ].join('\n');

  for (const cmd of pythonCandidates) {
    if (!cmd) continue;
    try {
      const { stdout } = await execFileAsync(cmd, ['-c', probeScript], {
        encoding: 'utf-8',
        timeout: 2500,
        windowsHide: true,
      });
      const parsed = JSON.parse(stdout.trim());
      return {
        available: true,
        command: cmd,
        version: parsed.version || null,
        executable: parsed.executable || cmd,
        hasPillow: Boolean(parsed.hasPillow),
        hasPsutil: Boolean(parsed.hasPsutil),
        hasWin32: Boolean(parsed.hasWin32),
        inVenv: Boolean(parsed.inVenv),
        ready: process.platform === 'win32'
          ? Boolean(parsed.hasPillow && parsed.hasWin32)
          : Boolean(parsed.hasPillow),
      };
    } catch {
      // Try next Python candidate
    }
  }
  return {
    available: false,
    command: null,
    version: null,
    executable: null,
    hasPillow: false,
    hasPsutil: false,
    hasWin32: false,
    inVenv: false,
    ready: false,
  };
}

async function probeAdb() {
  try {
    const { stdout } = await execFileAsync('adb', ['devices'], {
      encoding: 'utf-8',
      timeout: 8000,
      windowsHide: true,
    });
    const connectedCount = stdout
      .split(/\r?\n/)
      .slice(1)
      .map((l) => l.trim())
      .filter((l) => /\bdevice$/.test(l)).length;
    return { available: true, connectedCount };
  } catch {
    return { available: false, connectedCount: 0 };
  }
}

async function probeWindowsFirewall(port, discoveryPort) {
  if (process.platform !== 'win32') {
    return { applicable: false, checked: false, tcpAllowed: true, udpAllowed: true };
  }
  const psScript = [
    `$tcp = $false; $udp = $false`,
    `try {`,
    `  $r1 = Get-NetFirewallRule -DisplayName "Antigravity Remote Bridge (TCP ${Number(port)})" -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' }`,
    `  if ($r1) { $tcp = $true }`,
    `  $r2 = Get-NetFirewallRule -DisplayName "Antigravity Remote Discovery (UDP ${Number(discoveryPort)})" -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' }`,
    `  if ($r2) { $udp = $true }`,
    `  [pscustomobject]@{ checked = $true; tcpAllowed = $tcp; udpAllowed = $udp } | ConvertTo-Json -Compress`,
    `} catch {`,
    `  [pscustomobject]@{ checked = $false; tcpAllowed = $false; udpAllowed = $false } | ConvertTo-Json -Compress`,
    `}`,
  ].join('; ');
  try {
    const { stdout } = await execFileAsync(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', psScript],
      { encoding: 'utf-8', timeout: 4500, windowsHide: true }
    );
    const parsed = JSON.parse(stdout.trim());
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

export async function getSetupChecks({
  port = 8787,
  discoveryPort = 8788,
  pythonCmd = '',
  webAppDir = null,
  force = false,
} = {}) {
  const webBuilt = Boolean(webAppDir && fs.existsSync(path.join(webAppDir, 'index.html')));
  const cacheKey = `${port}:${discoveryPort}:${pythonCmd}`;
  const now = Date.now();
  if (!force && cachedSetupChecks && cachedSetupCacheKey === cacheKey && now - cachedSetupChecksAt < SETUP_CACHE_TTL_MS) {
    return {
      ...cachedSetupChecks,
      webApp: { built: webBuilt, path: '/app/' },
    };
  }

  const candidates = Array.from(
    new Set([pythonCmd, 'python', 'python3', 'py'].filter(Boolean))
  );
  const [python, adb, firewall] = await Promise.all([
    probePython(candidates),
    probeAdb(),
    probeWindowsFirewall(port, discoveryPort),
  ]);

  const nodeMajor = Number(String(process.versions.node || '0').split('.')[0]) || 0;
  cachedSetupChecks = {
    node: { version: process.versions.node, ok: nodeMajor >= 22 },
    python,
    adb,
    firewall,
    webApp: { built: webBuilt, path: '/app/' },
    checkedAt: new Date().toISOString(),
  };
  cachedSetupChecksAt = now;
  cachedSetupCacheKey = cacheKey;
  return cachedSetupChecks;
}

export async function execWorkspaceShellCommand(cwd, commandLine) {
  const resolved = path.resolve(String(cwd || ''));
  if (!resolved || !fs.existsSync(resolved)) {
    throw new Error('Workspace path does not exist.');
  }
  const cmd = String(commandLine || '').trim();
  if (!cmd) throw new Error('Command cannot be empty.');
  const shell = process.platform === 'win32' ? 'powershell.exe' : '/bin/sh';
  const args = process.platform === 'win32' ? ['-NoProfile', '-Command', cmd] : ['-c', cmd];
  const { stdout, stderr } = await execFileAsync(shell, args, {
    cwd: resolved,
    encoding: 'utf-8',
    timeout: 30_000,
    maxBuffer: 1024 * 1024,
    windowsHide: true,
  });
  return {
    stdout: (stdout || '').slice(0, 60_000),
    stderr: (stderr || '').slice(0, 20_000),
  };
}
