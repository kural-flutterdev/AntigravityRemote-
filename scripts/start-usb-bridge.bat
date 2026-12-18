@echo off
setlocal
title Antigravity Remote USB Bridge (ADB)
if "%ANTIGRAVITY_REMOTE_PORT%"=="" set "ANTIGRAVITY_REMOTE_PORT=8787"

where adb >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
  echo [X] 'adb' was not found in PATH. Install Android SDK Platform-Tools and add adb to PATH.
  pause
  exit /b 1
)

echo Checking connected Android devices via ADB...
adb devices
echo Forwarding port %ANTIGRAVITY_REMOTE_PORT% from Android phone to PC...
adb reverse tcp:%ANTIGRAVITY_REMOTE_PORT% tcp:%ANTIGRAVITY_REMOTE_PORT%
if %ERRORLEVEL% EQU 0 (
  echo Success! In the Flutter app on your phone, connect to 127.0.0.1:%ANTIGRAVITY_REMOTE_PORT% over USB.
) else (
  echo Failed. Make sure USB Debugging is enabled and your phone is connected.
)
pause
