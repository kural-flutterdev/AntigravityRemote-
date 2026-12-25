<div align="center">

<img src="mobile_app/assets/antigravity_logo.png" alt="Antigravity Remote logo" width="88" />

# Antigravity Remote

**Control, monitor, and command your Antigravity AI coding sessions from your phone over Wi-Fi LAN or USB ADB.**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Node.js](https://img.shields.io/badge/Node.js-22%2B-339933?logo=node.js&logoColor=white)](bridge/package.json)
[![Flutter](https://img.shields.io/badge/Flutter-3.44%2B-02569B?logo=flutter&logoColor=white)](mobile_app/pubspec.yaml)
[![Python](https://img.shields.io/badge/Python-3.10%2B-3776AB?logo=python&logoColor=white)](bridge/requirements.txt)
[![CI](https://github.com/kural-flutterdev/AntigravityRemote-/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/kural-flutterdev/AntigravityRemote-/actions/workflows/ci.yml)

<br/>

[![Download Android APK](https://img.shields.io/badge/Download_APK-Latest_Android_Release-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kural-flutterdev/AntigravityRemote-/raw/main/releases/AntigravityRemote.apk)

<sub>On your phone? Tap the button above (or [`releases/AntigravityRemote.apk`](releases/AntigravityRemote.apk)) to download the APK directly.</sub>

[Features](#features) · [Architecture](#architecture) · [Quick Start](#quick-start) · [Easy Connect](#easy-connect-one-click-launcher) · [Security](#security-model) · [Development & Tests](#development--tests) · [Uninstall](#uninstall)

</div>

---

## Overview

**Antigravity Remote** turns your phone into a real-time remote cockpit for the [Antigravity](https://antigravity.google/) desktop coding agent. Watch live agent thoughts, tool calls, diffs, generated artifacts, and live PC screen frames — and dispatch follow-up prompts or new coding tasks from anywhere on your local network or over USB.

The host bridge is built with **zero third-party npm dependencies** (pure Node.js built-ins + an optional Python screen streamer) and plugs directly into the Antigravity Desktop App as an Auxiliary Pane **Sidecar**.

---

## Features

- **Zero-Friction Pairing & Easy Connect**:
  - **UDP LAN Auto-Discovery** (`8788`), **QR Code Scanner** (generated in pure JS via ISO/IEC 18004 without external QR libraries), **6-Digit Rotating PIN**, and **1-Click USB ADB Reverse Tunneling** (`127.0.0.1:8787`).
  - **Easy Connect Launcher** (`scripts/easy-connect.bat` / `.ps1` / `.mjs`) with a Desktop Shortcut generator that wakes the bridge, shows the PIN & QR dashboard, tunnels connected ADB devices, and launches the Android app automatically.
- **Live Agent Timeline (`Live` Tab)**:
  - Real-time `transcript.jsonl` streaming over a custom RFC-6455 WebSocket server with unified text selection across steps.
  - **Phone Image, Camera & File Uploads (`+` Composer Action)**: Attach multi-select gallery images, take a photo (Android/iOS), or pick any file from your phone (up to 25 MB) with live thumbnail/chip previews, optional text prompt, and clean user-bubble attachment badges.
  - **Quick Slash Prompts**: Built-in `/plan`, `/boost`, `/goal`, `/swarm`, `Status`, and `Run Tests` presets accessible directly from the `+` action sheet.
  - Collapsible model thinking steps, tool call arguments/outputs, Markdown assistant responses, token usage, and an **Artifacts Viewer** (Markdown, JSON, text, and images).
  - Automatic prompt queuing when an agent turn is actively running.
- **Live PC Screen Watch (`Screen` Tab)**:
  - Binary WebSocket JPEG frame stream (`bridge/screen_stream.py`) targeting either the **Antigravity window** (on Windows) or **Full Desktop**.
  - Pinch-to-zoom viewport, **Secondary Monitor (Landscape Full Screen)** immersive mode with auto-hiding OSD & quick prompt sheet, frame-diff deduplication, and **Eco / Balanced / HD / Sharp Monitor** quality presets (`2–8 FPS`, `720–1600px`).
- **Multi-Session Orchestration (`Chats` Tab & Slide-Out Projects Drawer)**:
  - Slide-out **Projects & Chat History Drawer** grouping sessions per workspace with live running indicators, `Show More` / `Show Less`, and quick new-task launching.
  - Search and filter conversations (`All`, `Running`, `Pinned`, `Starred`), pin/star/rename/archive/delete sessions, and switch between current Gemini 4 Hydrogen / Neon / Carbon and Orchestrator models.
- **Workspace, Git & Telemetry Inspector (`Projects` Tab)**:
  - Auto-discovers Antigravity workspaces, inspects `git status`, views color-coded diffs and recent commits, browses project files, and monitors host CPU, RAM, and connected ADB devices.
- **Material 3 Light/Dark UI & Zero-Install Web App (`/app/`)**:
  - Instant light/dark theme toggle in the app bar, plus a LAN-hosted Flutter Web client served at `/app/`.
- **Localhost Admin Dashboard (`http://127.0.0.1:8787/`)**:
  - Integrated Antigravity Sidecar Auxiliary Pane showing the pairing QR/PIN, paired mobile devices with instant revocation, live command audit log, and runtime toggles for screen watch and remote workspace shell (`!cmd`).

---

## Architecture

```mermaid
flowchart LR
    Phone["Flutter App<br/>(Android / Windows / Web)"]
    Easy["Easy Connect Launcher<br/>(Desktop Shortcut / CLI)"]

    subgraph PC["Developer Workstation"]
        Bridge["Host Bridge (Node.js 22+)<br/>HTTP :8787 · WS /ws · UDP :8788"]
        Screen["Screen Streamer (Python)<br/>Pillow + pywin32"]
        Sidecar["Antigravity Sidecar Pane<br/>& Language Server RPC"]
        Transcripts["Transcripts, Artifacts & Git<br/>~/.gemini/antigravity/brain"]
    end

    Phone <-->|"Wi-Fi LAN or USB adb reverse"| Bridge
    Easy -->|"Starts / probes + adb reverse"| Bridge
    Easy -->|"Launches via ADB"| Phone
    Bridge <-->|"Binary JPEG frames"| Screen
    Bridge <-->|"ConversationService RPC + agy CLI"| Sidecar
    Bridge -->|"Tails logs & Git diffs"| Transcripts
```

> See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full REST API, WebSocket JSON/binary protocol, and directory breakdown.

---

## Quick Start

### 1. Prerequisites

| Component | Version | Purpose |
| --- | --- | --- |
| [Node.js](https://nodejs.org/) | `22+` | Host Bridge server & sidecar (`zero npm dependencies`) |
| [Python](https://www.python.org/) | `3.10+` | Optional: live desktop/window screen streaming |
| [Flutter](https://flutter.dev/) | `3.44+` | Building/running the mobile, desktop, or web app (Dart `3.12+`) |
| [Android Platform-Tools (`adb`)](https://developer.android.com/tools/releases/platform-tools) | Latest | Optional: USB cable mode & Easy Connect app launch |

### 2. Clone & Run One-Command Setup (Recommended)

```bash
git clone https://github.com/kural-flutterdev/AntigravityRemote-.git
cd AntigravityRemote-

# Checks Node/Python/ADB/Flutter, sets up bridge/.venv for screen streaming,
# installs the Antigravity Sidecar plugin, offers Windows Firewall + shortcut setup,
# and optionally builds the zero-install Browser Web App (/app/).
node scripts/setup.mjs
```

*(On Windows, you can double-click `scripts\setup.bat`. Use `node scripts/setup.mjs --check` to inspect readiness without changing anything, or pass `--build-web` to enable the zero-install phone browser client at `http://<PC-IP>:8787/app/`.)*

Then **restart or reload Antigravity Desktop App** to activate the **Remote Bridge** pane.

> **Manual / Standalone Steps (Optional):**
> - Sidecar plugin only: `node scripts/install-sidecar-plugin.mjs` (or `.\scripts\install-sidecar-plugin.ps1`)
> - Screen streaming deps only: `pip install -r bridge/requirements.txt` (`bridge/.venv` is auto-detected when created by `setup.mjs`)
> - Windows Wi-Fi Firewall only (Admin PowerShell): `.\scripts\allow-firewall.ps1`
> - Without the Antigravity Desktop sidecar, the bridge still runs in standalone mode for local transcripts, Git/file inspection, telemetry, and screen streaming.

### 3. Launch with Easy Connect

**Windows (One-Click Desktop Shortcut):**

```powershell
# Created automatically by setup.mjs, or run manually:
powershell -ExecutionPolicy Bypass -File .\scripts\create-desktop-shortcut.ps1
```

Double-click **Antigravity Remote** on your Desktop (or run `scripts\easy-connect.bat` / `node scripts/easy-connect.mjs` on Windows, macOS, or Linux). Easy Connect automatically:
1. Checks `http://127.0.0.1:8787/api/health` (or starts the standalone bridge if needed).
2. Prints your **6-digit Pairing PIN** and **LAN Wi-Fi endpoints**.
3. Runs `adb reverse tcp:8787 tcp:8787` and launches **Antigravity Remote** on any connected Android phone.
4. Opens the local **Pairing QR & Setup Checklist Dashboard** in your browser.

### 4. Open on Your Phone

**Option A — Android APK (Fastest):**
1. Scan the **Android APK QR code** on the PC dashboard (or tap **[Download Android APK](https://github.com/kural-flutterdev/AntigravityRemote-/raw/main/releases/AntigravityRemote.apk)** from [`releases/AntigravityRemote.apk`](releases/AntigravityRemote.apk)).
2. Open the downloaded `.apk` on Android and allow **Install unknown apps** if prompted.

**Option B — Zero-Install Browser Web App (Optional):**
1. Run `node scripts/setup.mjs --build-web` on your PC (requires Flutter `3.44+`).
2. Visit `http://<PC-IP>:8787/app/` on your phone browser on the same Wi-Fi. The host URL is pre-filled automatically — just enter the 6-digit Pairing PIN.
   *(If the web app isn't built yet, `/app/` displays a direct APK download fallback page.)*

**Option C — Build Android APK from Source:**

```bash
cd mobile_app
flutter pub get
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

On Windows, you can also run `scripts\build-apk.bat` to build and update `releases\AntigravityRemote.apk`.

### 5. Pair & Command

1. Open **Antigravity Remote** on your phone.
2. Tap **Scan Host QR** (and scan the QR in Antigravity's **Remote Bridge** pane or `http://127.0.0.1:8787/`), **OR** tap your PC under **Discovered on Wi-Fi** and enter the 6-digit PIN, **OR** tap **USB ADB** (which checks `127.0.0.1:8787` automatically and prompts for the PIN when ready).
3. Send any prompt from the bottom composer and watch Antigravity execute live!

---

## Project Structure

```text
AntigravityRemote/
├── bridge/                     # Zero-dependency Node.js + Python Host Bridge
│   ├── server.mjs              # HTTP REST API, RFC-6455 WS server & Sidecar web UI
│   ├── antigravity_client.mjs  # Antigravity Language Server RPC, agy CLI & project resolver
│   ├── config.mjs              # Ephemeral PIN/QR secrets, hashed device tokens, audit log
│   ├── discovery.mjs           # UDP :8788 LAN auto-discovery broadcaster
│   ├── qr_svg.mjs              # Pure-JS ISO/IEC 18004 QR matrix & SVG generator
│   ├── screen_manager.mjs      # Subprocess lifecycle & binary frame broadcaster
│   ├── screen_stream.py        # Pillow + pywin32 live JPEG frame grabber
│   ├── transcript_watcher.mjs  # Live transcript.jsonl parser & artifact reader
│   ├── workspace_inspector.mjs # Git status/diff, directory browser & host telemetry
│   ├── public/index.html       # Loopback PC Admin & Pairing QR Dashboard
│   └── test/bridge.test.mjs    # Automated Node.js integration & unit tests
├── mobile_app/                 # Flutter client (Android, Windows, Web)
│   ├── lib/
│   │   ├── main.dart
│   │   ├── models/             # Conversation, TimelineStep, ScreenFrame, Git & Telemetry models
│   │   ├── screens/            # Pairing, QR Scanner, Live Session, Screen Watch, Chats, Workspace
│   │   ├── services/           # HTTP client, WebSocket controller, UDP LAN discovery
│   │   ├── theme/              # Light & Dark Material 3 theme tokens
│   │   └── widgets/            # Composer (+ uploads/prompts), timeline cards, projects drawer, task & allocator sheets
│   └── test/widget_test.dart   # Flutter unit & widget test suite
├── sidecar-plugin/             # Antigravity Desktop Sidecar plugin manifest & template
├── scripts/                    # Easy Connect launchers, shortcut, firewall & APK scripts
├── releases/                   # Prebuilt latest Android APK for 1-tap phone download
│   └── AntigravityRemote.apk
├── docs/ARCHITECTURE.md        # Protocol & component technical reference
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE                     # MIT License
```

---

## Security Model

- **Ephemeral Pairing**: A fresh cryptographic 6-digit PIN and 128-bit QR secret are generated on every bridge launch, with per-IP brute-force lockout (5 failed attempts -> 60s cooldown).
- **Hashed Device Tokens**: Paired phones receive a 256-bit Bearer token; only its SHA-256 hash is stored locally and verified via `crypto.timingSafeEqual`.
- **Loopback-Only Admin Control**: Pairing QR codes, PIN rotation, settings, and device revocation (`/` and `/_admin/*`) are strictly restricted to `127.0.0.1` / `::1`.
- **Safe Defaults**: Remote shell execution (`allowWorkspaceExec`) is **disabled by default**. All workspace and artifact paths are validated against path traversal.

> **Important:** LAN HTTP/WebSocket traffic is unencrypted on your local network. Never expose port `8787` directly to the public internet—use USB `adb reverse` or a private encrypted VPN (e.g., Tailscale/WireGuard) outside your local LAN. See [SECURITY.md](SECURITY.md) for details.

---

## Development & Tests

```bash
# 1. Run Host Bridge unit & WebSocket integration tests
cd bridge
npm test

# 2. Run Flutter static analysis & widget tests
cd ../mobile_app
flutter analyze
flutter test

# 3. Verify Python screen-streamer syntax
python -m py_compile ../bridge/screen_stream.py
```

### Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `ANTIGRAVITY_REMOTE_PORT` | `8787` | TCP port for HTTP API, WebSocket, and Admin Dashboard |
| `ANTIGRAVITY_REMOTE_DISCOVERY_PORT` | `8788` | UDP port for LAN host discovery |
| `ANTIGRAVITY_REMOTE_PYTHON` | auto (`bridge/.venv` → `python`/`python3`) | Python executable path override for `screen_stream.py` |
| `ANTIGRAVITY_REMOTE_WEB_DIR` | `bridge/public/app` or `mobile_app/build/web` | Override directory served at `/app/` for the Browser Web App |
| `ANTIGRAVITY_APP_DATA_DIR` | `~/.gemini/antigravity` | Override Antigravity brain/transcript root directory |
| `ANTIGRAVITY_CONFIG_ROOT` | `~/.gemini/config` | Target directory used by `install-sidecar-plugin.mjs` |

---

## Uninstall

To completely remove **Antigravity Remote** from your PC:

**Windows (PowerShell — run as Administrator to also remove Firewall rules):**

```powershell
Get-NetTCPConnection -LocalPort 8787 -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }; Remove-Item -Recurse -Force "$env:USERPROFILE\.gemini\config\plugins\antigravity-remote", "$([Environment]::GetFolderPath('Desktop'))\Antigravity Remote.lnk" -ErrorAction SilentlyContinue; Remove-NetFirewallRule -DisplayName "Antigravity Remote*" -ErrorAction SilentlyContinue
```

**macOS / Linux:**

```bash
rm -rf ~/.gemini/config/plugins/antigravity-remote
```

Then:
1. Delete the cloned `AntigravityRemote` folder (this also removes `bridge/.venv`, `bridge/data/`, and any web build files).
2. Restart or reload the **Antigravity Desktop App** to remove the **Remote Bridge** pane.
3. *(Optional)* If you paired an Android phone, uninstall **Antigravity Remote** from your phone (or run `adb uninstall com.antigravity.antigravity_remote`) and run `adb reverse --remove tcp:8787`.

---

## License

Released under the [MIT License](LICENSE).
