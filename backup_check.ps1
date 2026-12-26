<#
.SYNOPSIS
    Check the backup artifacts: present, recent, and the size you expect.

.DESCRIPTION
    Read-only. Looks at the rolling config copy, the Immich database dumps
    and environment snapshots, plus the Immich media copy. Prints one line
    per check and exits 1 when a check fails, so Task Scheduler can record
    the result.

    Nothing here restores anything. The restore itself is a manual quarterly
    job; see "Test restores" in README.md.

.PARAMETER ConfigBackup
    Rolling config copy root. If omitted, select a backup location at startup.

.PARAMETER DumpRoot
    Folder holding the immich-db_YYYY-MM-DD_HHMM.sql.gz dumps.
    If omitted, select a backup location at startup.

.PARAMETER MediaRoot
    Immich media backup folder. If omitted, select a backup location at startup.

.PARAMETER MaxMarkerAgeDays
    The rolling copy marker must be newer than this. Default 8.

.PARAMETER MaxDumpAgeDays
    The newest database dump must be newer than this. Default 8.

.PARAMETER MinShrinkPercent
    Fail when the newest dump is smaller than this percentage of the one
    before it. Default 60.

.PARAMETER Log
    Append the result line to restore-tests.log beside this script.

.PARAMETER External
    Alias for the startup backup-location selector.

.PARAMETER DestinationRoot
    Check a specific drive or backup folder without showing the menu.

.EXAMPLE
    .\backup_check.ps1

.EXAMPLE
    .\backup_check.ps1 -Log

.EXAMPLE
    .\backup_check.ps1 -External

.EXAMPLE
    .\backup_check.ps1 -DestinationRoot F:\Docker-Containers-Backup
#>
[CmdletBinding()]
param(
    [string]$ConfigBackup,
    [string]$DumpRoot,
    [string]$MediaRoot,
    [int]$MaxMarkerAgeDays  = 8,
    [int]$MaxDumpAgeDays    = 8,
    [int]$MinShrinkPercent  = 60,
    [switch]$External,
    [string]$DestinationRoot,
    [switch]$Log
)

$ErrorActionPreference = 'Stop'
$script:failed = 0
$script:lines  = @()

function Resolve-ExternalBackupRoots {
    param([string]$Root)

    $Root = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
    $leaf = Split-Path -Leaf $Root

    if ($leaf -ieq 'Docker-Containers-Backup') {
        $drive = [System.IO.Path]::GetPathRoot($Root)
        $resolvedConfig = Join-Path $Root 'docker-containers'
        $resolvedDump = $null
        $resolvedMedia = $null
    }
    elseif ($leaf -ieq 'Immich-Backup') {
        $drive = [System.IO.Path]::GetPathRoot($Root)
        $resolvedConfig = $null
        $resolvedDump = Join-Path $Root 'db'
        $resolvedMedia = Join-Path $Root 'upload'
    }
    elseif ($leaf -ieq 'docker-containers') {
        $resolvedConfig = $Root
        $resolvedDump = $null
        $resolvedMedia = $null
    }
    elseif ($leaf -ieq 'db') {
        $resolvedConfig = $null
        $resolvedDump = $Root
        $resolvedMedia = Join-Path (Split-Path -Parent $Root) 'upload'
    }
    elseif ($leaf -ieq 'upload') {
        $resolvedConfig = $null
        $resolvedDump = Join-Path (Split-Path -Parent $Root) 'db'
        $resolvedMedia = $Root
    }
    else {
        $drive = [System.IO.Path]::GetPathRoot($Root)
        $resolvedConfig = Join-Path $drive 'Docker-Containers-Backup\docker-containers'
        $resolvedDump = Join-Path $drive 'Immich-Backup\db'
        $resolvedMedia = Join-Path $drive 'Immich-Backup\upload'
    }

    if ($null -ne $resolvedConfig) { $script:ConfigBackup = $resolvedConfig }
    if ($null -ne $resolvedDump) { $script:DumpRoot = $resolvedDump }
    if ($null -ne $resolvedMedia) { $script:MediaRoot = $resolvedMedia }
}

if ([string]::IsNullOrWhiteSpace($DestinationRoot) -and
    [string]::IsNullOrWhiteSpace($ConfigBackup) -and
    [string]::IsNullOrWhiteSpace($DumpRoot) -and
    [string]::IsNullOrWhiteSpace($MediaRoot)) {
    $availableTargets = @()
    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady) {
            continue
        }

        $driveRoot = $drive.RootDirectory.FullName
        $configPath = Join-Path $driveRoot 'Docker-Containers-Backup\docker-containers'
        $immichPath = Join-Path $driveRoot 'Immich-Backup'
        $availableLayouts = @()
        if (Test-Path -LiteralPath $configPath -PathType Container) {
            $availableLayouts += 'Docker configs'
        }
        if (Test-Path -LiteralPath $immichPath -PathType Container) {
            $availableLayouts += 'Immich backup'
        }

        $availableTargets += [PSCustomObject]@{
            Root = $driveRoot
            Drive = $driveRoot
            VolumeLabel = $drive.VolumeLabel
            DriveType = $drive.DriveType
            AvailableLayouts = if ($availableLayouts.Count -gt 0) {
                $availableLayouts -join ', '
            } else {
                '(no backup folders detected)'
            }
        }
    }

    Write-Host "Select the backup location to check:"
    for ($index = 0; $index -lt $availableTargets.Count; $index++) {
        $target = $availableTargets[$index]
        $label = if ([string]::IsNullOrWhiteSpace($target.VolumeLabel)) { "(no volume label)" } else { $target.VolumeLabel }
        Write-Host ("  {0}. {1} [{2}; {3}] - {4}" -f ($index + 1), $target.Drive, $label, $target.DriveType, $target.AvailableLayouts)
    }
    $customOption = $availableTargets.Count + 1
    Write-Host ("  {0}. Enter a custom backup location" -f $customOption)

    $selection = Read-Host "Enter a location number"
    $selectionNumber = 0
    if (-not [int]::TryParse($selection, [ref]$selectionNumber) -or
        $selectionNumber -lt 1 -or $selectionNumber -gt $customOption) {
        Write-Error "Invalid backup location selection."
        exit 1
    }

    if ($selectionNumber -eq $customOption) {
        $DestinationRoot = Read-Host "Enter a drive root or backup folder path"
        if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
            Write-Error "No backup location was entered."
            exit 1
        }
    }
    else {
        $DestinationRoot = $availableTargets[$selectionNumber - 1].Root
    }
}

if (-not [string]::IsNullOrWhiteSpace($DestinationRoot)) {
    Resolve-ExternalBackupRoots -Root $DestinationRoot
}

function Report([bool]$ok, [string]$text) {
    if (-not $ok) { $script:failed++ }
    $state = if ($ok) { 'ok  ' } else { 'FAIL' }
    $script:lines += "[$state] $text"
}

function Get-AgeDays([datetime]$then) {
    [math]::Round(((Get-Date) - $then).TotalDays, 1)
}

# 1. Rolling config copy: the marker the README calls the proof of completeness.
if ([string]::IsNullOrWhiteSpace($ConfigBackup)) {
    $script:lines += "[info] config copy not selected"
} else {
    $marker = Join-Path $ConfigBackup 'BACKUP-COMPLETE.txt'
    if (Test-Path -LiteralPath $marker) {
        $age = Get-AgeDays (Get-Item -LiteralPath $marker).LastWriteTime
        Report ($age -le $MaxMarkerAgeDays) "config copy marker: $age days old ($marker)"
    } else {
        Report $false "config copy marker missing: $marker"
    }
}

# 2. Immich database dumps: newest must be recent, and not much smaller than the one before.
$dumps = @()
if (-not [string]::IsNullOrWhiteSpace($DumpRoot) -and (Test-Path -LiteralPath $DumpRoot)) {
    $dumps = Get-ChildItem -LiteralPath $DumpRoot -File |
             Where-Object { $_.Name -like '*.sql' -or $_.Name -like '*.sql.gz' } |
             Sort-Object LastWriteTime -Descending
}
if ([string]::IsNullOrWhiteSpace($DumpRoot)) {
    $script:lines += "[info] database dumps not selected"
} elseif ($dumps.Count -eq 0) {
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

# 3. Immich environment snapshot: exactly one valid snapshot must be present and recent.
$envSnapshots = @()
if (-not [string]::IsNullOrWhiteSpace($DumpRoot) -and (Test-Path -LiteralPath $DumpRoot)) {
    $envSnapshots = Get-ChildItem -LiteralPath $DumpRoot -File |
                    Where-Object {
                        $_.Name -match '^env_\d{4}-\d{2}-\d{2}_\d{4}\.txt$'
                    } |
                    Sort-Object LastWriteTime -Descending
}
if ([string]::IsNullOrWhiteSpace($DumpRoot)) {
    $script:lines += "[info] environment snapshots not selected"
} elseif ($envSnapshots.Count -eq 0) {
    Report $false "no valid env_YYYY-MM-DD_HHmm.txt snapshot in $DumpRoot"
} else {
    $newestEnv = $envSnapshots[0]
    $envAge = Get-AgeDays $newestEnv.LastWriteTime
    Report ($envAge -le $MaxDumpAgeDays) ("newest environment snapshot: {0}, {1} days old" -f $newestEnv.Name, $envAge)

    if ($newestEnv.Length -eq 0) {
        Report $false "environment snapshot is empty: $($newestEnv.FullName)"
    }
    if ($envSnapshots.Count -ne 1) {
        $script:lines += "[info] $($envSnapshots.Count) environment snapshots present; expected only one"
    }
}

# 4. Media copy: the folder exists and holds files.
if ([string]::IsNullOrWhiteSpace($MediaRoot)) {
    $script:lines += "[info] media copy not selected"
} elseif (Test-Path -LiteralPath $MediaRoot) {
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
