@echo off
setlocal
set "REPO_ROOT=%~dp0.."
if "%ANTIGRAVITY_REMOTE_PORT%"=="" set "ANTIGRAVITY_REMOTE_PORT=8787"

echo Checking if Antigravity Remote Bridge is already listening on port %ANTIGRAVITY_REMOTE_PORT%...
powershell -NoProfile -Command "try { $r = Invoke-RestMethod -Uri 'http://127.0.0.1:%ANTIGRAVITY_REMOTE_PORT%/api/health' -TimeoutSec 2; if ($r.ok) { Write-Host 'Bridge already running! Opening local pairing dashboard...'; Start-Process 'http://127.0.0.1:%ANTIGRAVITY_REMOTE_PORT%/'; exit 0 } } catch { exit 1 }"
if %ERRORLEVEL% EQU 0 goto :eof

where node >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
  echo [X] Node.js 22+ is required. Install it from https://nodejs.org/ and retry.
  pause
  exit /b 1
)

echo Starting standalone Antigravity Remote Bridge from "%REPO_ROOT%\bridge"...
cd /d "%REPO_ROOT%\bridge"
node server.mjs
pause
