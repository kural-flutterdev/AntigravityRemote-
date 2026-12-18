# Contributing to Antigravity Remote

Thank you for your interest in contributing to **Antigravity Remote**!

## Development Setup

### Prerequisites
- **Node.js 22+** (the Host Bridge uses zero third-party npm packages)
- **Python 3.10+** (optional, for live desktop/window screen streaming)
- **Flutter 3.44+ / Dart 3.12+** (for the mobile/desktop/web client)
- **Android SDK / `adb`** (optional, for APK builds and USB ADB tunneling)

### Running Tests Locally

1. **Bridge tests (Node.js built-in test runner):**
   ```bash
   cd bridge
   npm test
   ```

2. **Flutter static analysis & widget/unit tests:**
   ```bash
   cd mobile_app
   flutter pub get
   flutter analyze
   flutter test
   ```

3. **Python syntax check (screen streamer):**
   ```bash
   python -m py_compile bridge/screen_stream.py
   ```

## Pull Request Guidelines
- Keep the Host Bridge dependency-free (`node:*` built-in modules only) unless there is a compelling reason.
- Never commit files from `bridge/data/`, `.env`, `local.properties`, or compiled `.apk` binaries.
- Ensure `npm test`, `flutter analyze`, and `flutter test` pass before opening a PR.
- Add tests for any new API endpoints, WebSocket message types, transcript parsers, or Flutter widgets.
