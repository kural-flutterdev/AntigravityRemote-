$ErrorActionPreference = 'Stop'
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) {
    Write-Host "[X] Node.js 22+ is required. Install it from https://nodejs.org/ and retry." -ForegroundColor Red
    exit 1
}
& $nodeCmd.Source (Join-Path $PSScriptRoot 'install-sidecar-plugin.mjs')
exit $LASTEXITCODE
