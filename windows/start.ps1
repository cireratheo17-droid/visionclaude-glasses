# Start Claude Code with the VisionClaude channel (Windows).
# Approval prompts stay on: only VisionClaude's reply tools are pre-approved.
# While this window is open, the PC won't go to sleep on its own (closing the
# laptop lid can still sleep it: see WINDOWS.md).

$Repo    = Split-Path -Parent $PSScriptRoot
$Session = Join-Path $Repo 'session'
if (-not (Test-Path (Join-Path $Session '.mcp.json'))) {
  Write-Host "Run windows\setup.cmd first." -ForegroundColor Red
  exit 1
}
# The Claude Code installer puts claude.exe here but may not add it to PATH.
$env:Path += ';' + (Join-Path $env:USERPROFILE '.local\bin') + ';' + (Join-Path $env:USERPROFILE '.bun\bin')
if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
  Write-Host "Claude Code isn't installed. Run windows\setup.cmd." -ForegroundColor Red
  exit 1
}

# Keep the PC awake while VisionClaude runs (released when this window closes).
Add-Type -Namespace VC -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
[VC.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null  # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

Set-Location $Session
Write-Host "Starting Claude Code with VisionClaude. Keep this window open; approve requests here." -ForegroundColor Cyan
& claude --dangerously-load-development-channels "server:visionclaude" @args
