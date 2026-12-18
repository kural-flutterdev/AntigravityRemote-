param(
    [int]$Port = $(if ($env:ANTIGRAVITY_REMOTE_PORT) { [int]$env:ANTIGRAVITY_REMOTE_PORT } else { 8787 }),
    [switch]$NoBrowser,
    [switch]$NoPause
)

$ErrorActionPreference = 'SilentlyContinue'
try {
    $Host.UI.RawUI.WindowTitle = 'Antigravity Remote - Easy Connect'
} catch {}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$BridgeDir = Join-Path $RepoRoot 'bridge'
$ServerScript = Join-Path $BridgeDir 'server.mjs'
$HealthUrl = "http://127.0.0.1:$Port/api/health"
$DashboardUrl = "http://127.0.0.1:$Port/"

Write-Host ""
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "   ANTIGRAVITY REMOTE - EASY CONNECT      " -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host ""

function Get-BridgeHealth {
    try {
        return Invoke-RestMethod -Uri $HealthUrl -TimeoutSec 2
    } catch {
        return $null
    }
}

$health = Get-BridgeHealth
if (-not $health -or -not $health.ok) {
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) {
        Write-Host "[X] Node.js 22+ was not found in PATH. Install Node.js from https://nodejs.org/" -ForegroundColor Red
        if (-not $NoPause) {
            Write-Host ""
            Write-Host "Press any key to close this window..." -ForegroundColor DarkGray
            $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
        }
        exit 1
    }
    if (-not (Test-Path $ServerScript)) {
        Write-Host "[X] Bridge server script not found at $ServerScript" -ForegroundColor Red
        exit 1
    }

    Write-Host "[!] Sidecar on port $Port is not responding. Starting standalone bridge..." -ForegroundColor Yellow
    $env:ANTIGRAVITY_REMOTE_PORT = "$Port"
    Start-Process -FilePath $nodeCmd.Source -ArgumentList "`"$ServerScript`"" -WorkingDirectory $BridgeDir | Out-Null

    for ($i = 0; $i -lt 12; $i++) {
        Start-Sleep -Milliseconds 500
        $health = Get-BridgeHealth
        if ($health -and $health.ok) { break }
    }
}

if ($health -and $health.ok) {
    $state = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/_admin/state" -TimeoutSec 3
    $pin = $state.pairing.pin
    $hosts = ($state.pairing.hosts | ForEach-Object { "${_}:$Port" }) -join '  |  '
    if (-not $hosts) { $hosts = "127.0.0.1:$Port" }

    Write-Host "Bridge Status   : " -NoNewline
    if ($state.antigravity.connected) {
        Write-Host "SIDECAR ACTIVE (Live Antigravity Control)" -ForegroundColor Green
    } else {
        Write-Host "STANDALONE MODE (Open Antigravity App for full control)" -ForegroundColor Yellow
    }
    Write-Host "Pairing PIN     : " -NoNewline
    Write-Host $pin -ForegroundColor Green
    Write-Host "Wi-Fi Endpoints : $hosts" -ForegroundColor White
    Write-Host ""

    # Auto-forward port and launch app on any connected ADB phone
    $adbCmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($adbCmd) {
        $adbLines = (& $adbCmd.Source devices 2>$null) | Select-String '\bdevice$'
        if ($adbLines) {
            foreach ($m in $adbLines) {
                $serial = ($m.Line -split '\s+')[0]
                Write-Host "[ADB] Tunneling tcp:$Port -> $serial ..." -ForegroundColor Cyan
                & $adbCmd.Source -s $serial reverse "tcp:$Port" "tcp:$Port" | Out-Null
                $pkg = (& $adbCmd.Source -s $serial shell pm list packages com.antigravity.antigravity_remote 2>$null)
                if ($pkg -match 'com\.antigravity\.antigravity_remote') {
                    Write-Host "[ADB] Launching Antigravity Remote on $serial ..." -ForegroundColor Green
                    & $adbCmd.Source -s $serial shell am start -n com.antigravity.antigravity_remote/.MainActivity | Out-Null
                }
            }
            Write-Host "      On your phone: tap 'USB ADB' (127.0.0.1:$Port) and enter PIN $pin" -ForegroundColor Gray
        } else {
            Write-Host "[ADB] No USB/Wireless ADB device attached (Wi-Fi QR/Discovery still active)." -ForegroundColor DarkGray
        }
    } else {
        Write-Host "[ADB] 'adb' not found in PATH (Wi-Fi QR/Discovery still active)." -ForegroundColor DarkGray
    }

    if (-not $NoBrowser) {
        Write-Host ""
        Write-Host "Opening Pairing QR Dashboard at $DashboardUrl ..." -ForegroundColor Cyan
        Start-Process $DashboardUrl
    }
} else {
    Write-Host "[X] Could not reach or start Antigravity Remote Bridge on port $Port." -ForegroundColor Red
}

if (-not $NoPause) {
    Write-Host ""
    Write-Host "Press any key to close this window..." -ForegroundColor DarkGray
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}
