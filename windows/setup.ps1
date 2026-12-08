# VisionClaude - Windows setup (the PC side).
# Run it by double-clicking windows\setup.cmd. Safe to re-run.
# The iPhone app is built in the cloud (see WINDOWS.md); this script sets up
# Claude Code + the channel server on this PC, and Tailscale so your phone can
# reach it from anywhere.

param([switch]$Auto)  # -Auto: answer yes to every question
$ErrorActionPreference = 'Stop'
$Repo    = Split-Path -Parent $PSScriptRoot
$Channel = Join-Path $Repo 'ClaudeVision\channel'
$Session = Join-Path $Repo 'session'
$Port    = 18790

function Ok($m)   { Write-Host "  [ok] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!]  $m" -ForegroundColor Yellow }
function Fail($m) { Write-Host "  [x]  $m" -ForegroundColor Red }
function Step($m) { Write-Host ""; Write-Host $m -ForegroundColor Cyan }
function AskYes($q) { if ($Auto) { Write-Host "  $q -> yes (auto)"; return $true }; $a = Read-Host "  $q [Y/n]"; return -not ($a -match '^[Nn]') }
# JSON without a byte-order mark (Windows PowerShell 5's UTF8 adds one, which breaks JSON readers).
function WriteJson($obj, $path) {
  $json = $obj | ConvertTo-Json -Depth 6
  [System.IO.File]::WriteAllText($path, $json, (New-Object System.Text.UTF8Encoding $false))
}
function RefreshPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path','User') + ';' +
              (Join-Path $env:USERPROFILE '.bun\bin')
}

Write-Host "VisionClaude setup (Windows)" -ForegroundColor White

# 1. Bun -------------------------------------------------------------------
Step "1/5  Bun (runs the channel server)"
RefreshPath
$env:Path += ';' + (Join-Path $env:USERPROFILE '.local\bin')
if (-not (Get-Command bun -ErrorAction SilentlyContinue)) {
  if (AskYes "Bun is missing. Install it now (official installer from bun.sh)?") {
    powershell -NoProfile -ExecutionPolicy Bypass -Command "irm bun.sh/install.ps1 | iex"
    RefreshPath
  }
}
if (-not (Get-Command bun -ErrorAction SilentlyContinue)) { Fail "Bun not found. Install it from https://bun.sh and re-run."; exit 1 }
$Bun = (Get-Command bun).Source
Ok "Bun $(& $Bun --version)"

# 2. Claude Code -------------------------------------------------------------
Step "2/5  Claude Code"
if (Get-Command claude -ErrorAction SilentlyContinue) {
  Ok "Claude Code $((& claude --version 2>$null) -split ' ' | Select-Object -First 1)"
  Write-Host "      Updating it (channels need a recent version)..."
  try { & claude update 2>$null | Out-Null } catch {}
} elseif (AskYes "Claude Code is missing. Install it now (official installer from claude.ai)?") {
  powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://claude.ai/install.ps1 | iex"
  $env:Path += ';' + (Join-Path $env:USERPROFILE '.local\bin')
  if (Get-Command claude -ErrorAction SilentlyContinue) { Ok "Claude Code installed. Sign in later by running start.cmd." }
  else { Warn "Claude Code install didn't finish. Run:  irm https://claude.ai/install.ps1 | iex" }
} else {
  Warn "Claude Code not found. Install it (PowerShell):  irm https://claude.ai/install.ps1 | iex"
  Warn "Then sign in by running:  claude   and re-run this setup."
}

# 3. Channel server ------------------------------------------------------------
Step "3/5  Channel server"
Push-Location $Channel
try { & $Bun install --frozen-lockfile | Out-Null } finally { Pop-Location }
Ok "Dependencies installed"

New-Item -ItemType Directory -Force -Path (Join-Path $Session '.claude') | Out-Null
$mcp = @{ mcpServers = @{ visionclaude = @{ command = $Bun; args = @('run', (Join-Path $Channel 'server.ts')) } } }
WriteJson $mcp (Join-Path $Session '.mcp.json')
# Only VisionClaude's own reply tools are pre-approved. Everything else Claude does
# from the glasses still asks you in the terminal first.
$settings = @{
  enabledMcpjsonServers = @('visionclaude')
  permissions = @{ allow = @('mcp__visionclaude__reply', 'mcp__visionclaude__edit_message', 'Read(~/.claude/channels/visionclaude/**)') }
}
WriteJson $settings (Join-Path $Session '.claude\settings.local.json')
Ok "Launch folder ready: session\"

# 4. Tailscale (use it anywhere, on cellular) -------------------------------------
Step "4/5  Tailscale (lets your phone reach this PC from anywhere)"
$ts = Get-Command tailscale -ErrorAction SilentlyContinue
if (-not $ts -and (Test-Path 'C:\Program Files\Tailscale\tailscale.exe')) { $ts = Get-Item 'C:\Program Files\Tailscale\tailscale.exe' }
if (-not $ts) {
  Warn "Tailscale is not installed. Without it the app only works on your home Wi-Fi."
  if ((Get-Command winget -ErrorAction SilentlyContinue) -and (AskYes "Install Tailscale now with winget?")) {
    winget install --id tailscale.tailscale -e --accept-source-agreements --accept-package-agreements
    if (Test-Path 'C:\Program Files\Tailscale\tailscale.exe') { $ts = Get-Item 'C:\Program Files\Tailscale\tailscale.exe' }
  } else {
    Warn "Get it free at https://tailscale.com/download/windows, then re-run this setup."
  }
}
$TsIp = $null
if ($ts) {
  $tsExe = if ($ts -is [System.Management.Automation.CommandInfo]) { $ts.Source } else { $ts.FullName }
  try { $TsIp = (& $tsExe ip -4 2>$null | Select-Object -First 1) } catch {}
  if ($TsIp -match '^100\.') { Ok "Tailscale is on. This PC's address: $TsIp" }
  else { $TsIp = $null; Warn "Tailscale is installed but not signed in. Open Tailscale from the Start menu, sign in, then re-run." }
}

# 5. Firewall: allow the phone in (Tailscale + home network only) -------------------
Step "5/5  Windows Firewall"
$RuleName = 'VisionClaude (port 18790)'
if (Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue) {
  Ok "Firewall rule already there"
} else {
  Write-Host "  Windows will ask for admin permission to add one firewall rule:"
  Write-Host "  allow port $Port, only from Tailscale (100.64.0.0/10) and your home network."
  $cmd = "New-NetFirewallRule -DisplayName '$RuleName' -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Any -RemoteAddress 100.64.0.0/10,LocalSubnet | Out-Null"
  try {
    Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', $cmd
    if (Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue) { Ok "Firewall rule added" }
    else { Warn "Firewall rule not added. If the phone can't connect, re-run setup and click Yes." }
  } catch { Warn "Skipped (no admin permission). If the phone can't connect, re-run setup and click Yes." }
}

Write-Host ""
Write-Host "Done. Next:" -ForegroundColor White
Write-Host "  1. Double-click windows\start.cmd (accept the development-channel prompt)."
Write-Host "     The dashboard opens at http://localhost:$Port with your Host and Token."
if ($TsIp) { Write-Host "  2. In the iPhone app: Host = $TsIp, Port = $Port, Token = from the dashboard." }
else       { Write-Host "  2. In the iPhone app: Host = the IP on the dashboard, Port = $Port, Token = from the dashboard." }
Write-Host "  3. Install Tailscale on the iPhone too and sign in with the SAME account."
