# Security Policy & Threat Model

## Architecture Security Guarantees

Antigravity Remote is designed for **local-first personal workstation control** over trusted Wi-Fi LAN or USB ADB:

1. **Ephemeral Pairing Credentials**:
   - Every bridge startup generates a fresh cryptographic 6-digit Pairing PIN (`crypto.randomInt`) and a 128-bit QR `pairingSecret`.
   - Pairing attempts are rate-limited per IP (5 failed attempts trigger a 60-second lockout).
2. **Hashed Bearer Device Tokens**:
   - Successful pairing issues a 256-bit random bearer token to the mobile client.
   - Only the SHA-256 hash is persisted in `bridge/data/bridge-config.json`, compared with `crypto.timingSafeEqual`.
   - Individual devices can be revoked anytime from the localhost Admin Dashboard (`/_admin/revoke`).
3. **Loopback-Only Admin Surface**:
   - The pairing QR code, PIN rotation, device revocation, and bridge settings (`/` and `/_admin/*`) are strictly restricted to loopback addresses (`127.0.0.1`, `::1`, `::ffff:127.0.0.1`).
4. **Opt-In Dangerous Capabilities**:
   - Live Screen Watch (`allowScreenWatch`) can be toggled off at runtime.
   - Remote workspace shell execution (`allowWorkspaceExec`) is **disabled by default** and must be explicitly enabled from the PC dashboard.
5. **Path Traversal Protection**:
   - Workspace file previews, directory listings, Git diff targets, and transcript artifact endpoints validate normalized paths against workspace/brain roots.

## Network Exposure Notice
- Traffic over LAN uses HTTP/WS (unencrypted on the local network unless tunneled over USB `adb reverse`, Tailscale, or a reverse proxy with TLS).
- **Do not expose TCP port 8787 directly to the public internet.** Prefer USB ADB (`127.0.0.1:8787`) or an encrypted private mesh VPN (e.g., Tailscale/WireGuard) when outside your home/office network.

## Reporting a Vulnerability
Please report security issues privately via GitHub Security Advisories or by contacting the repository maintainer rather than opening a public issue with exploit details.
