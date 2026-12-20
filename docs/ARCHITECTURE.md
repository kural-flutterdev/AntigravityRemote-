# Architecture & Protocol Reference

This document details the internal architecture, REST endpoints, WebSocket framing, and discovery protocols used by **Antigravity Remote**.

---

## 1. Component Overview

1. **Host Bridge (`bridge/server.mjs`)**
   - Built strictly on Node.js standard library modules (`node:http`, `node:crypto`, `node:dgram`, `node:child_process`, `node:fs`, `node:sqlite`).
   - Serves three surfaces on a single HTTP server (default port `8787`):
     - **Public health & pairing**: `GET /api/health`, `POST /api/pair`
     - **Loopback Admin UI & API** (`127.0.0.1` / `::1` only): `/`, `/_admin/*`
     - **Authenticated Remote API & WebSocket**: `/api/*`, `/ws`
   - Optionally attaches to Antigravity Desktop's `sidecar_sdk` (`SidecarApp`) when `ANTIGRAVITY_SIDECAR_WEB_PORT` is present.

2. **Antigravity Client (`bridge/antigravity_client.mjs`)**
   - Communicates with Antigravity's Language Server over local Connect RPC (`ConversationService/ListConversations`, `GetConversation`, `CreateConversation`, `UpdateConversation`, `DeleteConversation`).
   - Dispatches follow-up user messages via `agy agentapi send-message --as-user` and automatically queues messages if the active turn is busy, flushing when `RUN_STATE_IDLE` is observed.
   - Discovers desktop workspaces cross-platform from Antigravity's `storage.json`, `state.vscdb`, `~/.gemini/projects.json`, `~/.gemini/trustedFolders.json`, and user-added custom folders.

3. **Transcript Watcher (`bridge/transcript_watcher.mjs`)**
   - Reads and caches `~/.gemini/antigravity/brain/<conversationId>/.system_generated/logs/transcript.jsonl` keyed by `mtimeMs` + `size`.
   - Parses `USER_INPUT`, `PLANNER_RESPONSE` (thoughts, tool calls, assistant markdown, token usage), `GENERIC` tool outputs, `SYSTEM_MESSAGE`, and `ERROR_MESSAGE`.
   - Lists and serves safe conversation artifacts (`.md`, `.txt`, `.json`, `.png`, `.jpg`, `.jpeg`, `.webp`, `.html`).

4. **Screen Streamer (`bridge/screen_manager.mjs` + `bridge/screen_stream.py`)**
   - Lazy-spawns `screen_stream.py` only when at least one authenticated WebSocket client subscribes to screen watch (`screen_subscribe`) and `allowScreenWatch` is enabled.
   - Captures either the Antigravity window (`pywin32` + `psutil` on Windows) or full primary desktop (`Pillow.ImageGrab`).
   - Deduplicates unchanged frames via a `64x36` MD5 thumbnail check (forcing a heartbeat frame every `2.5s`) and streams `[uint32BE metaLen][uint32BE jpegLen][meta JSON][jpeg]` over `stdout` to Node.js.

5. **Easy Connect (`scripts/easy-connect.*`)**
   - Probes `127.0.0.1:8787/api/health`, starts `bridge/server.mjs` in standalone mode if no sidecar is active, reads `/_admin/state` to print the current Pairing PIN and LAN IPv4 addresses, forwards `adb reverse tcp:8787 tcp:8787` and starts `com.antigravity.antigravity_remote/.MainActivity` on connected devices, and opens the QR dashboard.

---

## 2. Pairing & LAN Discovery Protocol

### UDP Discovery (Port `8788`)
- Mobile clients send `"ANTIGRAVITY_REMOTE_DISCOVER"` via UDP broadcast (`255.255.255.255:8788`) and localhost (`127.0.0.1:8788`).
- The bridge broadcasts every 5 seconds and replies immediately with:
  ```json
  {
    "service": "antigravity-remote",
    "version": 1,
    "name": "HOST-NAME",
    "hosts": ["192.168.1.50"],
    "port": 8787,
    "sidecarConnected": true,
    "requiresPin": true
  }
  ```

### QR Code Payload (`bridge/qr_svg.mjs`)
Rendered locally as SVG via an ISO/IEC 18004 pure-JS encoder (Byte mode, ECC Level L):
```json
{
  "service": "antigravity-remote",
  "version": 1,
  "name": "HOST-NAME",
  "hosts": ["192.168.1.50"],
  "port": 8787,
  "pin": "123456",
  "pairingSecret": "32-hex-chars"
}
```

### Authentication Exchange
- Client calls `POST /api/pair` with `{ pin | pairingSecret, deviceName, platform }`.
- Server returns a 256-bit `token`, storing `sha256(token)` in `bridge/data/bridge-config.json`.
- Subsequent HTTP requests pass `Authorization: Bearer <token>`; WebSocket connections pass `Authorization` header or `?token=<token>`.

---

## 3. HTTP REST Endpoints

| Endpoint | Auth | Description |
| --- | --- | --- |
| `GET /api/health` | Public | Bridge health, version, hostname, sidecar connection status |
| `POST /api/pair` | PIN / QR secret | Exchange pairing credentials for a device Bearer token |
| `GET /api/bootstrap` | Bearer | Initial conversations, workspaces, models, telemetry, settings |
| `GET /api/conversations` | Bearer | List conversations (`?includeArchived=true`) |
| `GET /api/conversations/:id` | Bearer | Timeline steps, token usage, artifacts list, queued messages |
| `POST /api/conversations/:id/messages` | Bearer | Send follow-up command to existing conversation |
| `PATCH /api/conversations/:id` | Bearer | Update annotations (`title`, `pinned`, `starred`, `archived`) |
| `DELETE /api/conversations/:id` | Bearer | Delete conversation |
| `GET /api/conversations/:id/artifact?path=` | Bearer | Read artifact text or image bytes |
| `POST /api/uploads?name=` | Bearer | Upload binary image or file from phone (`<= 25 MB`) into `bridge/data/uploads/` |
| `GET /api/uploads/:savedName` | Bearer | Download an uploaded attachment (path-traversal guarded) |
| `POST /api/commands` | Bearer | Create conversation (`mode: "new"`), continue, or run workspace shell (`mode: "shell"`), with optional `attachments` and slash-command expansion |
| `GET /api/projects` / `POST /api/projects` | Bearer | List discovered workspaces or register custom directory |
| `GET /api/workspace/git?projectId=` | Bearer | Branch, changed files, and recent commits |
| `GET /api/workspace/diff?projectId=&file=` | Bearer | Unstaged `git diff --no-color` |
| `GET /api/workspace/files?projectId=&path=` | Bearer | Browse directory entries |
| `GET /api/workspace/file?projectId=&path=` | Bearer | Read text file preview (`<= 512 KB`) |
| `POST /api/screen/config` | Bearer | Update `fps`, `width`, `quality`, `target` |
| `GET /api/telemetry` | Bearer | Host CPU/RAM metrics and `adb devices -l` |
| `GET /api/audit` | Bearer | Recent mobile command audit entries |
| `GET /` & `/_admin/*` | Loopback only | Admin pairing UI, PIN rotation, toggles, device revocation, ADB reverse |

---

## 4. WebSocket Protocol (`/ws`)

### Client -> Server (JSON Text Frames)
- `{"type": "ping"}`
- `{"type": "watch_conversation", "conversationId": "<uuid>"}`
- `{"type": "screen_subscribe", "enabled": true, "config": {"fps": 4, "width": 960, "quality": 65, "target": "antigravity"}}`
- `{"type": "screen_config", "fps": 8, "width": 1280, "quality": 80, "target": "desktop"}`
- `{"type": "command", "requestId": "req-1", "mode": "new|continue|shell", "conversationId": "...", "prompt": "...", "model": "gemini-4-hydrogen-xhigh", "projectId": "..."}`

### Server -> Client
- **Text JSON Frames**: `welcome`, `pong`, `conversations_list`, `transcript_update`, `command_accepted`, `command_result`, `agent_finished`, `screen_status`.
- **Binary Screen Frame** (magic byte `0x53` `'S'`):
  ```text
  [1 byte: 0x53] [2 bytes uint16BE: metaLen] [metaLen bytes: UTF-8 JSON] [JPEG payload]
  ```
