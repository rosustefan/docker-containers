<#
.SYNOPSIS
    Check the backup artifacts: present, recent, and the size you expect.

.DESCRIPTION
    Read-only. Looks at the rolling config copy, the Immich database dumps
    and the Immich media copy. Prints one line per check and exits 1 when a
    check fails, so Task Scheduler can record the result.

    Nothing here restores anything. The restore itself is a manual quarterly
    job; see "Test restores" in README.md.

.PARAMETER ConfigBackup
    Rolling config copy root.
    Default: E:\Docker-Containers-Backup\docker-containers

.PARAMETER DumpRoot
    Folder holding the immich-db_YYYY-MM-DD_HHMM.sql.gz dumps.
    Default: M:\Immich\backup

.PARAMETER MediaRoot
    Immich media backup folder.
    Default: E:\Immich-Backup

.PARAMETER MaxMarkerAgeDays
    The rolling copy marker must be newer than this. Default 8.

.PARAMETER MaxDumpAgeDays
    The newest database dump must be newer than this. Default 8.

.PARAMETER MinShrinkPercent
    Fail when the newest dump is smaller than this percentage of the one
    before it. Default 60.

.PARAMETER Log
    Append the result line to restore-tests.log beside this script.

.EXAMPLE
    .\backup_check.ps1

.EXAMPLE
    .\backup_check.ps1 -Log
#>
[CmdletBinding()]
param(
    [string]$ConfigBackup   = 'E:\Docker-Containers-Backup\docker-containers',
    [string]$DumpRoot       = 'M:\Immich\backup',
    [string]$MediaRoot      = 'E:\Immich-Backup',
    [int]$MaxMarkerAgeDays  = 8,
    [int]$MaxDumpAgeDays    = 8,
    [int]$MinShrinkPercent  = 60,
    [switch]$Log
)

$ErrorActionPreference = 'Stop'
$script:failed = 0
$script:lines  = @()

function Report([bool]$ok, [string]$text) {
    if (-not $ok) { $script:failed++ }
    $state = if ($ok) { 'ok  ' } else { 'FAIL' }
    $script:lines += "[$state] $text"
}

function Get-AgeDays([datetime]$then) {
    [math]::Round(((Get-Date) - $then).TotalDays, 1)
}

# 1. Rolling config copy: the marker the README calls the proof of completeness.
$marker = Join-Path $ConfigBackup 'BACKUP-COMPLETE.txt'
if (Test-Path -LiteralPath $marker) {
    $age = Get-AgeDays (Get-Item -LiteralPath $marker).LastWriteTime
    Report ($age -le $MaxMarkerAgeDays) "config copy marker: $age days old ($marker)"
} else {
    Report $false "config copy marker missing: $marker"
}

# 2. Immich database dumps: newest must be recent, and not much smaller than the one before.
$dumps = @()
if (Test-Path -LiteralPath $DumpRoot) {
    $dumps = Get-ChildItem -LiteralPath $DumpRoot -File |
             Where-Object { $_.Name -like '*.sql' -or $_.Name -like '*.sql.gz' } |
             Sort-Object LastWriteTime -Descending
}
if ($dumps.Count -eq 0) {
    Report $false "no .sql or .sql.gz dumps in $DumpRoot"
} else {
    $newest = $dumps[0]
    $age = Get-AgeDays $newest.LastWriteTime
    $mb  = [math]::Round($newest.Length / 1MB, 2)
    Report ($age -le $MaxDumpAgeDays) ("newest dump: {0}, {1} MB, {2} days old" -f $newest.Name, $mb, $age)

    if ($dumps.Count -ge 2) {
        $prev = $dumps[1]
        if ($prev.Length -gt 0) {
            $pct = [math]::Round(100 * $newest.Length / $prev.Length, 1)
            Report ($pct -ge $MinShrinkPercent) ("newest dump is {0}% of {1}; floor is {2}%" -f $pct, $prev.Name, $MinShrinkPercent)
        }
    } else {
        $script:lines += "[info] only one dump present, no size comparison possible"
    }
}

# 3. Media copy: the folder exists and holds files.
if (Test-Path -LiteralPath $MediaRoot) {
    $media = Get-ChildItem -LiteralPath $MediaRoot -Recurse -File -ErrorAction SilentlyContinue |
             Measure-Object -Property Length -Sum
    $gb = [math]::Round($media.Sum / 1GB, 2)
    Report ($media.Count -gt 0) ("media copy: {0} files, {1} GB in {2}" -f $media.Count, $gb, $MediaRoot)
} else {
    Report $false "media copy folder missing: $MediaRoot"
}

$script:lines | ForEach-Object { Write-Host $_ }

if ($Log) {
    $logPath = Join-Path $PSScriptRoot 'restore-tests.log'
    $stamp = Get-Date -Format s
    $status = if ($script:failed -eq 0) { 'ok' } else { "failed=$($script:failed)" }
    "$stamp $status" | Add-Content -LiteralPath $logPath
}

if ($script:failed -gt 0) { exit 1 }
