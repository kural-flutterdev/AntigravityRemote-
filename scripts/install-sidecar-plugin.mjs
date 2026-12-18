import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..');
const PLUGIN_SRC = path.join(REPO_ROOT, 'sidecar-plugin');
const BRIDGE_ENTRY = path.join(REPO_ROOT, 'bridge', 'server.mjs');

function resolveConfigRoot() {
  if (process.env.ANTIGRAVITY_CONFIG_ROOT) {
    return path.resolve(process.env.ANTIGRAVITY_CONFIG_ROOT);
  }
  return path.join(os.homedir(), '.gemini', 'config');
}

function main() {
  if (!fs.existsSync(BRIDGE_ENTRY)) {
    throw new Error(`Bridge entrypoint not found: ${BRIDGE_ENTRY}`);
  }
  const configRoot = resolveConfigRoot();
  const pluginDest = path.join(configRoot, 'plugins', 'antigravity-remote');
  const assetsDest = path.join(pluginDest, 'assets');
  const sidecarDest = path.join(pluginDest, 'sidecars', 'remote-bridge');

  fs.mkdirSync(assetsDest, { recursive: true });
  fs.mkdirSync(sidecarDest, { recursive: true });

  fs.copyFileSync(path.join(PLUGIN_SRC, 'plugin.json'), path.join(pluginDest, 'plugin.json'));
  fs.copyFileSync(path.join(PLUGIN_SRC, 'assets', 'logo.svg'), path.join(assetsDest, 'logo.svg'));

  const template = fs.readFileSync(
    path.join(PLUGIN_SRC, 'sidecars', 'remote-bridge', 'sidecar.template.json'),
    'utf-8'
  );
  const rendered = template.replace('{{BRIDGE_ENTRY}}', BRIDGE_ENTRY.replace(/\\/g, '/'));
  fs.writeFileSync(path.join(sidecarDest, 'sidecar.json'), rendered, 'utf-8');

  console.log('[OK] Installed Antigravity Remote Sidecar plugin:');
  console.log(`     Plugin dir : ${pluginDest}`);
  console.log(`     Bridge path: ${BRIDGE_ENTRY.replace(/\\/g, '/')}`);
  console.log('');
  console.log('Restart or reload Antigravity Desktop App to activate the "Remote Bridge" pane.');
}

main();
