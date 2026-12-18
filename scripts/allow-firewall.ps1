param(
    [int]$Port = $(if ($env:ANTIGRAVITY_REMOTE_PORT) { [int]$env:ANTIGRAVITY_REMOTE_PORT } else { 8787 }),
    [int]$DiscoveryPort = $(if ($env:ANTIGRAVITY_REMOTE_DISCOVERY_PORT) { [int]$env:ANTIGRAVITY_REMOTE_DISCOVERY_PORT } else { 8788 })
)

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[!] Please run this script in an Administrator PowerShell prompt." -ForegroundColor Yellow
    Write-Host "    Right-click PowerShell -> Run as Administrator -> run:`n    `"$PSCommandPath`"" -ForegroundColor Gray
    exit 1
}

Write-Host "Adding Windows Firewall inbound rules for Antigravity Remote (Private network)..." -ForegroundColor Cyan

New-NetFirewallRule -DisplayName "Antigravity Remote Bridge (TCP $Port)" `
  -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Private `
  -ErrorAction SilentlyContinue | Out-Null

New-NetFirewallRule -DisplayName "Antigravity Remote Discovery (UDP $DiscoveryPort)" `
  -Direction Inbound -Protocol UDP -LocalPort $DiscoveryPort -Action Allow -Profile Private `
  -ErrorAction SilentlyContinue | Out-Null

Write-Host "Done! Verify rules below:" -ForegroundColor Green
Get-NetFirewallRule -DisplayName "Antigravity Remote*" | Select-Object DisplayName, Enabled, Action, Profile | Format-Table -AutoSize
