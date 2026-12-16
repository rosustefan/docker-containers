[CmdletBinding()]
param(
  [switch]$Apply,
  [string]$DestinationRoot
)

$sourceRoot = "M:\Immich\upload"
$expectedFolders = @("library", "upload", "profile")
$excludedDirectories = @("thumbs", "encoded-video", "backups")

function Test-ImmichMediaLayout {
  param([string]$Path)

  if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    return $false
  }

  foreach ($folder in $expectedFolders) {
    if (-not (Test-Path -LiteralPath (Join-Path $Path $folder) -PathType Container)) {
      return $false
    }
  }

  return $true
}

if (-not (Test-ImmichMediaLayout -Path $sourceRoot)) {
  Write-Error "Source '$sourceRoot' is missing or does not contain the expected library, upload, and profile folders."
  exit 1
}

$selectedVolumeLabel = $null

if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
  $availableTargets = @()

  foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
    if (-not $drive.IsReady -or $drive.DriveType -eq [System.IO.DriveType]::CDRom) {
      continue
    }

    if ($drive.RootDirectory.FullName -ieq [System.IO.Path]::GetPathRoot($sourceRoot)) {
      continue
    }

    $candidateRoot = Join-Path $drive.RootDirectory.FullName "Immich-Backup"
    $candidateMedia = Join-Path $candidateRoot "upload"
    if (Test-ImmichMediaLayout -Path $candidateMedia) {
      $availableTargets += [PSCustomObject]@{
        Root = $candidateRoot
        Drive = $drive.RootDirectory.FullName
        VolumeLabel = $drive.VolumeLabel
      }
    }
  }

  if ($availableTargets.Count -eq 0) {
    Write-Error "No ready drive contains an Immich-Backup\upload folder with the expected media layout. Connect the backup drive or pass -DestinationRoot."
    exit 1
  }

  Write-Host "Select the backup destination:"
  for ($index = 0; $index -lt $availableTargets.Count; $index++) {
    $target = $availableTargets[$index]
    $label = if ([string]::IsNullOrWhiteSpace($target.VolumeLabel)) { "(no volume label)" } else { $target.VolumeLabel }
    Write-Host ("  {0}. {1} [{2}] - {3}" -f ($index + 1), $target.Drive, $label, $target.Root)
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
  $DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot)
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

$targetMedia = Join-Path $DestinationRoot "upload"
if (-not (Test-Path -LiteralPath $DestinationRoot -PathType Container) -or
    -not (Test-ImmichMediaLayout -Path $targetMedia)) {
  Write-Error "Destination '$DestinationRoot' is missing or does not contain the expected library, upload, and profile folders."
  exit 1
}

$sourceFullPath = [System.IO.Path]::GetFullPath($sourceRoot).TrimEnd("\")
$targetFullPath = [System.IO.Path]::GetFullPath($targetMedia).TrimEnd("\")
if ($targetFullPath -ieq $sourceFullPath -or
    $targetFullPath.StartsWith($sourceFullPath + "\", [System.StringComparison]::OrdinalIgnoreCase) -or
    $sourceFullPath.StartsWith($targetFullPath + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
  Write-Error "Source and destination paths overlap; refusing to run."
  exit 1
}

$volumeDescription = if ([string]::IsNullOrWhiteSpace($selectedVolumeLabel)) {
  $selectedDrive
} else {
  "$selectedDrive [$selectedVolumeLabel]"
}

Write-Host "Source:      $sourceRoot"
Write-Host "Destination: $targetMedia"
Write-Host "Drive:       $volumeDescription"

$robocopyBaseArgs = @(
  $sourceRoot,
  $targetMedia,
  "/MIR",
  "/COPY:DAT",
  "/DCOPY:DAT",
  "/R:2",
  "/W:5",
  "/NP",
  "/NDL",
  "/XD"
) + $excludedDirectories

Write-Host "`nPreviewing the mirror operation. Review all *EXTRA File entries; these are destination-only files that will be deleted."
& robocopy @robocopyBaseArgs /L
$previewExitCode = $LASTEXITCODE
if ($previewExitCode -ge 8) {
  Write-Error "Robocopy preview failed with exit code $previewExitCode."
  exit 1
}

if (-not $Apply) {
  Write-Host "`nDry run only; no files were changed. Re-run with -Apply to review the preview and confirm before applying it."
  exit 0
}

if ($previewExitCode -eq 0) {
  Write-Host "`nThe destination already matches the source; no changes are needed."
  exit 0
}

$confirmation = Read-Host "`nType PURGE to apply this mirror and delete destination-only files"
if ($confirmation -cne "PURGE") {
  Write-Host "Cancelled; no files were changed."
  exit 0
}

if (-not (Test-ImmichMediaLayout -Path $sourceRoot) -or
    -not (Test-ImmichMediaLayout -Path $targetMedia)) {
  Write-Error "Source or destination is no longer available with the expected layout; refusing to apply."
  exit 1
}

$currentDrive = [System.IO.DriveInfo]::GetDrives() |
  Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
  Select-Object -First 1
if ($null -eq $currentDrive -or
    (-not [string]::IsNullOrWhiteSpace($selectedVolumeLabel) -and $currentDrive.VolumeLabel -cne $selectedVolumeLabel)) {
  Write-Error "The selected destination drive is no longer ready or its volume label changed; refusing to apply."
  exit 1
}

& robocopy @robocopyBaseArgs
$applyExitCode = $LASTEXITCODE
if ($applyExitCode -ge 8) {
  Write-Error "Robocopy mirror failed with exit code $applyExitCode."
  exit 1
}

Write-Host "Mirror cleanup completed successfully (Robocopy exit code $applyExitCode)."
