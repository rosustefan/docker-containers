[CmdletBinding()]
param(
  [string]$DestinationRoot
)

$ErrorActionPreference = "Stop"

$sourceMediaRoot = "M:\Immich\upload"
$sourceDbRoot = "M:\Immich\backup"
$internalBackupRoot = "E:\Immich-Backup"
$systemDriveRoot = [System.IO.Path]::GetPathRoot($env:SystemDrive + "\")
$excludedDirectories = @("thumbs", "encoded-video", "backups")
$expectedMediaFolders = @("library", "upload", "profile")

function Test-ImmichMediaLayout {
  param([string]$Path)

  if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    return $false
  }

  foreach ($folder in $expectedMediaFolders) {
    if (-not (Test-Path -LiteralPath (Join-Path $Path $folder) -PathType Container)) {
      return $false
    }
  }

  return $true
}

function Get-ValidDatabaseDumps {
  $dumps = @(Get-ChildItem -LiteralPath $sourceDbRoot -Filter "immich-db_*.sql.gz" -File |
    Where-Object { $_.Name -match '^immich-db_\d{4}-\d{2}-\d{2}_\d{4}\.sql\.gz$' } |
    Sort-Object -Property LastWriteTime -Descending)

  if ($dumps.Count -eq 0) {
    throw "No valid Immich database dumps were found in '$sourceDbRoot'. Run backup.ps1 to create one before copying."
  }

  $smallDumps = @($dumps | Where-Object { $_.Length -lt 250KB })
  if ($smallDumps.Count -gt 0) {
    throw "Database dump(s) are smaller than 250 KB; refusing to copy: $($smallDumps.Name -join ', ')"
  }

  return $dumps
}

function Get-ValidEnvironmentDumps {
  $dumps = @(Get-ChildItem -LiteralPath $sourceDbRoot -Filter "env_*.txt" -File |
    Where-Object { $_.Name -match '^env_\d{4}-\d{2}-\d{2}_\d{4}\.txt$' } |
    Sort-Object -Property LastWriteTime -Descending)

  if ($dumps.Count -eq 0) {
    throw "No valid Immich environment snapshots were found in '$sourceDbRoot'."
  }

  $emptyDumps = @($dumps | Where-Object { $_.Length -eq 0 })
  if ($emptyDumps.Count -gt 0) {
    throw "Environment snapshot(s) are empty; refusing to copy: $($emptyDumps.Name -join ', ')"
  }

  return $dumps
}

if (-not (Test-ImmichMediaLayout -Path $sourceMediaRoot)) {
  Write-Error "Source '$sourceMediaRoot' is missing or does not contain the expected library, upload, and profile folders."
  exit 1
}

if (-not (Test-Path -LiteralPath $sourceDbRoot -PathType Container)) {
  Write-Error "Database dump source '$sourceDbRoot' is not available."
  exit 1
}

try {
  $databaseDumps = @(Get-ValidDatabaseDumps)
  $environmentDumps = @(Get-ValidEnvironmentDumps)
}
catch {
  Write-Error $_.Exception.Message
  exit 1
}

$protectedDriveRoots = @(
  [System.IO.Path]::GetPathRoot($sourceMediaRoot),
  [System.IO.Path]::GetPathRoot($internalBackupRoot),
  $systemDriveRoot
) | Select-Object -Unique

$selectedVolumeLabel = $null
$selectedDrive = $null

if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
  $availableTargets = @()

  foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
    if (-not $drive.IsReady -or
        ($drive.DriveType -ne [System.IO.DriveType]::Fixed -and $drive.DriveType -ne [System.IO.DriveType]::Removable)) {
      continue
    }

    $driveRoot = $drive.RootDirectory.FullName
    if ($protectedDriveRoots -contains $driveRoot) {
      continue
    }

    $availableTargets += [PSCustomObject]@{
      Root = Join-Path $driveRoot "Immich-Backup"
      Drive = $driveRoot
      VolumeLabel = $drive.VolumeLabel
      DriveType = $drive.DriveType
    }
  }

  if ($availableTargets.Count -eq 0) {
    Write-Error "No eligible backup drive is ready. Connect the USB drive or pass its Immich-Backup path with -DestinationRoot."
    exit 1
  }

  Write-Host "Select the external backup destination:"
  for ($index = 0; $index -lt $availableTargets.Count; $index++) {
    $target = $availableTargets[$index]
    $label = if ([string]::IsNullOrWhiteSpace($target.VolumeLabel)) { "(no volume label)" } else { $target.VolumeLabel }
    Write-Host ("  {0}. {1} [{2}; {3}] - {4}" -f ($index + 1), $target.Drive, $label, $target.DriveType, $target.Root)
  }

  $selection = Read-Host "Enter a destination number"
  $selectionNumber = 0
  if (-not [int]::TryParse($selection, [ref]$selectionNumber) -or
      $selectionNumber -lt 1 -or $selectionNumber -gt $availableTargets.Count) {
    Write-Error "Invalid destination selection."
    exit 1
  }

  $selectedTarget = $availableTargets[$selectionNumber - 1]
  $DestinationRoot = $selectedTarget.Root
  $selectedDrive = $selectedTarget.Drive
  $selectedVolumeLabel = $selectedTarget.VolumeLabel
}
else {
  $DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd("\")
  $selectedDrive = [System.IO.Path]::GetPathRoot($DestinationRoot)
  $selectedTarget = [System.IO.DriveInfo]::GetDrives() |
    Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
    Select-Object -First 1

  if ($null -eq $selectedTarget) {
    Write-Error "Destination drive '$selectedDrive' is not ready."
    exit 1
  }
  $selectedVolumeLabel = $selectedTarget.VolumeLabel
}

$DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd("\")
$selectedDrive = [System.IO.Path]::GetPathRoot($DestinationRoot)
if ($protectedDriveRoots -contains $selectedDrive) {
  Write-Error "Destination drive '$selectedDrive' is protected (system, Immich source, or existing internal backup); refusing to use it."
  exit 1
}

if ((Split-Path -Leaf $DestinationRoot) -ine "Immich-Backup") {
  Write-Error "Destination must be the Immich-Backup directory on the selected drive."
  exit 1
}

$targetMediaRoot = Join-Path $DestinationRoot "upload"
$targetDbRoot = Join-Path $DestinationRoot "db"
$targetMediaFullPath = [System.IO.Path]::GetFullPath($targetMediaRoot).TrimEnd("\")
$sourceMediaFullPath = [System.IO.Path]::GetFullPath($sourceMediaRoot).TrimEnd("\")
if ($targetMediaFullPath -ieq $sourceMediaFullPath -or
    $targetMediaFullPath.StartsWith($sourceMediaFullPath + "\", [System.StringComparison]::OrdinalIgnoreCase) -or
    $sourceMediaFullPath.StartsWith($targetMediaFullPath + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
  Write-Error "Source and destination paths overlap; refusing to run."
  exit 1
}

$volumeDescription = if ([string]::IsNullOrWhiteSpace($selectedVolumeLabel)) {
  "$selectedDrive [$($selectedTarget.DriveType)]"
} else {
  "$selectedDrive [$selectedVolumeLabel; $($selectedTarget.DriveType)]"
}

Write-Host "`nSource media:       $sourceMediaRoot"
Write-Host "Source DB dumps:    $sourceDbRoot"
Write-Host "Destination media:  $targetMediaRoot (additive; no media is deleted)"
Write-Host "Destination DB:     $targetDbRoot (mirrors current valid DB and env dump sets)"
Write-Host "Selected drive:     $volumeDescription"
Write-Host "DB dumps to copy:   $($databaseDumps.Count); newest: $($databaseDumps[0].Name)"
Write-Host "Env dumps to copy:  $($environmentDumps.Count); newest: $($environmentDumps[0].Name)"
Write-Host "`nThe DB mirror removes destination dump files not present in the source's retained set."

$confirmation = Read-Host "Type BACKUP to continue"
if ($confirmation -cne "BACKUP") {
  Write-Host "Cancelled; no files were changed."
  exit 0
}

$currentDrive = [System.IO.DriveInfo]::GetDrives() |
  Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
  Select-Object -First 1
if ($null -eq $currentDrive -or
    (-not [string]::IsNullOrWhiteSpace($selectedVolumeLabel) -and $currentDrive.VolumeLabel -cne $selectedVolumeLabel)) {
  Write-Error "The selected destination drive is no longer ready or its volume label changed; refusing to copy."
  exit 1
}

if (-not (Test-ImmichMediaLayout -Path $sourceMediaRoot)) {
  Write-Error "Immich media source is no longer available with the expected layout; refusing to copy."
  exit 1
}

try {
  $databaseDumps = @(Get-ValidDatabaseDumps)
  $environmentDumps = @(Get-ValidEnvironmentDumps)
}
catch {
  Write-Error $_.Exception.Message
  exit 1
}

New-Item -ItemType Directory -Path $targetMediaRoot -Force | Out-Null
New-Item -ItemType Directory -Path $targetDbRoot -Force | Out-Null

Write-Host "`nCopying Immich media additively..."
& robocopy $sourceMediaRoot $targetMediaRoot /E /COPY:DAT /DCOPY:DAT /XD "$sourceMediaRoot\thumbs" "$sourceMediaRoot\encoded-video" "$sourceMediaRoot\backups" /R:2 /W:5 /ETA /NDL
$mediaExitCode = $LASTEXITCODE
if ($mediaExitCode -ge 8) {
  Write-Error "Robocopy media copy failed with exit code $mediaExitCode."
  exit 1
}

Write-Host "Copying the retained database dumps..."
& robocopy $sourceDbRoot $targetDbRoot "immich-db_*.sql.gz" "env_*.txt" /MIR /COPY:DAT /DCOPY:DAT /R:2 /W:5 /ETA /NDL
$dbExitCode = $LASTEXITCODE
if ($dbExitCode -ge 8) {
  Write-Error "Robocopy database dump copy failed with exit code $dbExitCode."
  exit 1
}

Write-Host "External backup completed successfully (media exit code $mediaExitCode; database exit code $dbExitCode)."
