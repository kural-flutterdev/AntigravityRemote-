@echo off
setlocal
where node >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
  echo [X] Node.js 22+ is required. Install it from https://nodejs.org/ and retry.
  pause
  exit /b 1
)
node "%~dp0setup.mjs" %*
set "EXIT_CODE=%ERRORLEVEL%"
if "%EXIT_CODE%" NEQ "0" pause
exit /b %EXIT_CODE%
