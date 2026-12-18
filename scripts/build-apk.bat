@echo off
setlocal
set "REPO_ROOT=%~dp0.."

where flutter >nul 2>nul
if %ERRORLEVEL% NEQ 0 (
  echo [X] Flutter SDK was not found in PATH. Install Flutter and retry.
  exit /b 1
)

cd /d "%REPO_ROOT%\mobile_app"
call flutter pub get
if %ERRORLEVEL% NEQ 0 exit /b %ERRORLEVEL%

call flutter build apk --release
if %ERRORLEVEL% NEQ 0 exit /b %ERRORLEVEL%

if not exist "%REPO_ROOT%\releases" mkdir "%REPO_ROOT%\releases"
copy /Y "%REPO_ROOT%\mobile_app\build\app\outputs\flutter-apk\app-release.apk" "%REPO_ROOT%\releases\AntigravityRemote.apk" >nul
if %ERRORLEVEL% NEQ 0 exit /b %ERRORLEVEL%

echo.
echo Built "%REPO_ROOT%\releases\AntigravityRemote.apk"
echo Install via USB: adb install -r "%REPO_ROOT%\releases\AntigravityRemote.apk"
