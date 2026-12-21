<#
.SYNOPSIS
    Flip the VS Code coding assistant between the local models (llama-swap in
    WSL + Continue) and GitHub Copilot.

.DESCRIPTION
    Mode "local"  starts llama-swap in WSL (/home/sar/start-llama-swap.sh) and
    warns you to use the VS Code profile llama-local-ai.
    Mode "copilot" stops llama-swap and llama-server, frees the GPU, and warns
    you to use the profile github-copilot-ai.
    The -ui modes do the same WSL work and then open a new VS Code window in
    the matching profile with `code --profile <name>`.
    "status" starts nothing; it prints what is running and what VRAM is free.

    Switch profiles inside VS Code with the profile icon at the bottom-left of
    the activity bar. The profile itself toggles extensions and settings; this
    script only drives the WSL processes.

.PARAMETER Mode
    local      start llama-swap, bring the local models back
    copilot    stop llama-swap and llama-server, free the VRAM
    local-ui   local  + open VS Code in profile llama-local-ai
    copilot-ui copilot + open VS Code in profile github-copilot-ai
    status     what is running now (processes, models on :8080, VRAM)

.EXAMPLE
    .\switch-ai.ps1 local

.EXAMPLE
    .\switch-ai.ps1 copilot-ui

.EXAMPLE
    .\switch-ai.ps1 -Help

.NOTES
    The WSL command strings below contain NO double quotes: PowerShell 5.1
    strips them when handing the string to wsl.exe and bash then sees a broken
    command. Keep it that way. pgrep -x is used for llama-swap because
    pgrep -f llama-swap matches the bash -lc that carries the command.
#>
param(
    [Parameter(Position = 0)]
    [ValidateSet('copilot', 'local', 'status', 'copilot-ui', 'local-ui')]
    [string]$Mode,

    [Alias('h')]
    [switch]$Help
)

function Show-Usage {
    Write-Host ""
    Write-Host "switch-ai.ps1 - local models (llama-swap + Continue) <-> GitHub Copilot" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Usage:  .\switch-ai.ps1 <mode>"
    Write-Host "        .\switch-ai.ps1 -Help | -h"
    Write-Host ""
    Write-Host "Modes" -ForegroundColor Cyan
    Write-Host "  local        start llama-swap in WSL; use profile llama-local-ai"
    Write-Host "  copilot      stop llama-swap + llama-server; use profile github-copilot-ai"
    Write-Host "  local-ui     local, then open VS Code in profile llama-local-ai"
    Write-Host "  copilot-ui   copilot, then open VS Code in profile github-copilot-ai"
    Write-Host "  status       show processes, models on 127.0.0.1:8080, free VRAM"
    Write-Host ""
    Write-Host "The profile switch itself is inside VS Code: profile icon, bottom-left."
    Write-Host "Full notes: README.md, 'Switching between local and Copilot'."
    Write-Host ""
}

if ($Help -or -not $Mode) {
    Show-Usage
    return
}

function Invoke-Wsl([string]$Command) {
    wsl.exe -e bash -lc $Command
}

function Open-ProfileWindow([string]$Profile) {
    if (-not (Get-Command code -ErrorAction SilentlyContinue)) {
        Write-Host "code CLI not on PATH - open VS Code and pick the profile by hand" -ForegroundColor Yellow
        return
    }
    Write-Host "Opening a VS Code window in profile $Profile..." -ForegroundColor Cyan
    & code --profile $Profile
}

function Show-ProfileReminder([string]$Profile, [string]$UiMode) {
    Write-Host ""
    Write-Host "VS Code: profile $Profile" -ForegroundColor Cyan
    Write-Host "  Click the profile icon (bottom-left of the activity bar) -> $Profile"
    Write-Host "  or open a window in it directly:  .\switch-ai.ps1 $UiMode"
    Write-Host ""
}

$StartCmd  = 'if pgrep -x llama-swap >/dev/null; then echo already-running; else nohup $HOME/start-llama-swap.sh > $HOME/llama-swap.log 2>&1 & sleep 1; echo started; fi'
$StopCmd   = 'pkill -x llama-swap; sleep 2; pkill -f llama[-]server; sleep 1; pgrep -x llama-swap || echo swap-stopped; pgrep -af llama[-]server || echo server-stopped'

switch ($Mode) {
    'status' {
        Write-Host "--- llama-swap and llama-server in WSL ---" -ForegroundColor Cyan
        Invoke-Wsl 'pgrep -ax llama-swap || echo swap-not-running; pgrep -af llama[-]server || echo server-not-running'
        Write-Host "--- models on 127.0.0.1:8080 ---"
        Invoke-Wsl 'curl -s --max-time 3 http://127.0.0.1:8080/v1/models | head -c 300'
        Write-Host ""
        Invoke-Wsl 'nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader'
        Write-Host ""
    }

    'local' {
        Write-Host "Starting llama-swap in WSL..." -ForegroundColor Cyan
        Invoke-Wsl $StartCmd
        Start-Sleep -Seconds 4
        Invoke-Wsl 'curl -s --max-time 5 http://127.0.0.1:8080/v1/models | head -c 300'
        Write-Host ""
        Show-ProfileReminder 'llama-local-ai' 'local-ui'
    }

    'local-ui' {
        Invoke-Wsl $StartCmd | Out-Null
        Start-Sleep -Seconds 3
        Open-ProfileWindow 'llama-local-ai'
    }

    'copilot' {
        Write-Host "Stopping llama-swap and llama-server in WSL..." -ForegroundColor Cyan
        Invoke-Wsl $StopCmd
        Invoke-Wsl 'nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader'
        Show-ProfileReminder 'github-copilot-ai' 'copilot-ui'
    }

    'copilot-ui' {
        Invoke-Wsl $StopCmd | Out-Null
        Open-ProfileWindow 'github-copilot-ai'
    }
}
