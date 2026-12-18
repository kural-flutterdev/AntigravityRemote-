param(
    [string]$ShortcutName = 'Antigravity Remote'
)

$RepoRoot = Split-Path -Parent $PSScriptRoot
$TargetBat = Join-Path $PSScriptRoot 'easy-connect.bat'
$IconFile = Join-Path $RepoRoot 'mobile_app\windows\runner\resources\app_icon.ico'
$DesktopDir = [Environment]::GetFolderPath('Desktop')
$ShortcutPath = Join-Path $DesktopDir "$ShortcutName.lnk"

if (-not (Test-Path $TargetBat)) {
    Write-Host "[X] Launcher not found at $TargetBat" -ForegroundColor Red
    exit 1
}

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($ShortcutPath)
$shortcut.TargetPath = $TargetBat
$shortcut.WorkingDirectory = $RepoRoot
$shortcut.Description = 'Start Antigravity Remote Bridge, display QR/PIN, forward ADB port 8787, and launch on connected Android device'
if (Test-Path $IconFile) {
    $shortcut.IconLocation = "$IconFile,0"
}
$shortcut.Save()

Write-Host "[OK] Created Desktop shortcut: $ShortcutPath" -ForegroundColor Green
Write-Host "     Target: $TargetBat" -ForegroundColor Gray
