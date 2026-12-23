[CmdletBinding()]
param(
  [string]$DestinationRoot
)

$ErrorActionPreference = "Stop"

$repositoryRoot = $PSScriptRoot
$systemDriveRoot = [System.IO.Path]::GetPathRoot($env:SystemDrive + "\")
$sourceDriveRoot = [System.IO.Path]::GetPathRoot("M:\")
$repositoryDriveRoot = [System.IO.Path]::GetPathRoot($repositoryRoot)
$protectedDriveRoots = @($systemDriveRoot, $sourceDriveRoot, $repositoryDriveRoot) | Select-Object -Unique
$backupFolderName = "Docker-Containers-Backup"
$jellyfinConfig = Join-Path $repositoryRoot "jellyfin\config"
$qbittorrentConfig = Join-Path $repositoryRoot "qbittorrent\config"

function Invoke-CheckedRobocopy {
  param(
    [string]$Source,
    [string]$Destination,
    [string[]]$Options
  )

  & robocopy $Source $Destination @Options
  $exitCode = $LASTEXITCODE
  if ($exitCode -ge 8) {
    throw "Robocopy failed from '$Source' to '$Destination' with exit code $exitCode."
  }
}

function Copy-DeploymentFiles {
  param(
    [string]$Source,
    [string]$Destination,
    [string[]]$RequiredFiles,
    [string[]]$OptionalFiles
  )

  $filesToCopy = @()
  foreach ($file in $RequiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $Source $file) -PathType Leaf)) {
      throw "Required deployment file '$Source\$file' is missing."
    }
    $filesToCopy += $file
  }

  foreach ($file in $OptionalFiles) {
    $sourceFile = Join-Path $Source $file
    $destinationFile = Join-Path $Destination $file
    if (Test-Path -LiteralPath $sourceFile -PathType Leaf) {
      $filesToCopy += $file
    }
    elseif (Test-Path -LiteralPath $destinationFile -PathType Leaf) {
      Remove-Item -LiteralPath $destinationFile -Force
    }
  }

  New-Item -ItemType Directory -Path $Destination -Force | Out-Null
  $options = $filesToCopy + @("/COPY:DAT", "/R:2", "/W:5", "/ETA", "/NDL")
  Invoke-CheckedRobocopy -Source $Source -Destination $Destination -Options $options
}

function Remove-ExcludedBackupFolders {
  param([string[]]$Paths)

  foreach ($path in $Paths) {
    if (Test-Path -LiteralPath $path) {
      Write-Host "Removing excluded data from rolling copy: $path"
      Remove-Item -LiteralPath $path -Recurse -Force
    }
  }
}

if (-not (Test-Path -LiteralPath $jellyfinConfig -PathType Container)) {
  throw "Jellyfin config directory '$jellyfinConfig' is missing."
}
if (-not (Test-Path -LiteralPath $qbittorrentConfig -PathType Container)) {
  throw "qBittorrent config directory '$qbittorrentConfig' is missing."
}

$selectedTarget = $null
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
      Root        = Join-Path $driveRoot $backupFolderName
      Drive       = $driveRoot
      VolumeLabel = $drive.VolumeLabel
      DriveType   = $drive.DriveType
    }
  }

  if ($availableTargets.Count -eq 0) {
    throw "No eligible backup drive is ready. Connect E: or F:, or pass -DestinationRoot."
  }

  Write-Host "Select a backup destination:"
  for ($index = 0; $index -lt $availableTargets.Count; $index++) {
    $target = $availableTargets[$index]
    $label = if ([string]::IsNullOrWhiteSpace($target.VolumeLabel)) { "(no volume label)" } else { $target.VolumeLabel }
    Write-Host ("  {0}. {1} [{2}; {3}] - {4}" -f ($index + 1), $target.Drive, $label, $target.DriveType, $target.Root)
  }

  $selection = Read-Host "Enter a destination number"
  $selectionNumber = 0
  if (-not [int]::TryParse($selection, [ref]$selectionNumber) -or
    $selectionNumber -lt 1 -or $selectionNumber -gt $availableTargets.Count) {
    throw "Invalid destination selection."
  }

  $selectedTarget = $availableTargets[$selectionNumber - 1]
  $DestinationRoot = $selectedTarget.Root
}
else {
  $DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd("\")
  $selectedDrive = [System.IO.Path]::GetPathRoot($DestinationRoot)
  $selectedTarget = [System.IO.DriveInfo]::GetDrives() |
  Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
  Select-Object -First 1

  if ($null -eq $selectedTarget) {
    throw "Destination drive '$selectedDrive' is not ready."
  }

  $selectedTarget = [PSCustomObject]@{
    Root        = $DestinationRoot
    Drive       = $selectedTarget.RootDirectory.FullName
    VolumeLabel = $selectedTarget.VolumeLabel
    DriveType   = $selectedTarget.DriveType
  }
}

$DestinationRoot = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd("\")
$selectedDrive = [System.IO.Path]::GetPathRoot($DestinationRoot)
if ($protectedDriveRoots -contains $selectedDrive) {
  throw "Destination drive '$selectedDrive' is protected (system, repository, or media-source drive)."
}
if ((Split-Path -Leaf $DestinationRoot) -ine $backupFolderName) {
  throw "Destination must be the '$backupFolderName' directory on the selected drive."
}

$currentDrive = [System.IO.DriveInfo]::GetDrives() |
Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
Select-Object -First 1
if ($null -eq $currentDrive) {
  throw "Destination drive '$selectedDrive' is not ready."
}

$snapshotRoot = Join-Path $DestinationRoot "docker-containers"
if (Test-Path -LiteralPath $snapshotRoot -PathType Leaf) {
  throw "Rolling backup path '$snapshotRoot' exists as a file."
}

& docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
  throw "Docker is not available. Start Docker Desktop and try again."
}

$containerStates = @()
foreach ($containerName in @("jellyfin", "qbittorrent")) {
  $runningState = & docker inspect --format '{{.State.Running}}' $containerName 2>$null
  if ($LASTEXITCODE -ne 0) {
    throw "Cannot inspect container '$containerName'. Ensure it exists before backing up configs."
  }

  $containerStates += [PSCustomObject]@{
    Name       = $containerName
    WasRunning = (($runningState -join "").Trim() -eq "true")
  }
}

$volumeDescription = if ([string]::IsNullOrWhiteSpace($selectedTarget.VolumeLabel)) {
  "$selectedDrive [$($selectedTarget.DriveType)]"
}
else {
  "$selectedDrive [$($selectedTarget.VolumeLabel); $($selectedTarget.DriveType)]"
}

Write-Host "`nRolling destination: $snapshotRoot"
Write-Host "Drive:       $volumeDescription"
Write-Host "Containers:  Jellyfin=$($containerStates[0].WasRunning); qBittorrent=$($containerStates[1].WasRunning)"
Write-Host "The snapshot includes deployment files and service settings. It may contain passwords."
Write-Host "qBittorrent BT_backup is excluded; torrent queue and downloads are not backed up."
Write-Host "This updates one rolling copy. Files removed from included source folders and excluded cache/queue data may be deleted there; earlier dated snapshots are untouched."

$confirmation = Read-Host "Type BACKUP to continue"
if ($confirmation -cne "BACKUP") {
  Write-Host "Cancelled; no files or services were changed."
  exit 0
}

$currentDrive = [System.IO.DriveInfo]::GetDrives() |
Where-Object { $_.RootDirectory.FullName -ieq $selectedDrive -and $_.IsReady } |
Select-Object -First 1
if ($null -eq $currentDrive -or
  (-not [string]::IsNullOrWhiteSpace($selectedTarget.VolumeLabel) -and $currentDrive.VolumeLabel -cne $selectedTarget.VolumeLabel)) {
  throw "The selected destination drive is no longer ready or its volume label changed."
}
foreach ($container in $containerStates) {
  $runningState = & docker inspect --format '{{.State.Running}}' $container.Name 2>$null
  if ($LASTEXITCODE -ne 0) {
    throw "Cannot recheck container '$($container.Name)' before backup."
  }

  $runningStateText = ($runningState -join "").Trim()
  if (($runningStateText -ne "true" -and $runningStateText -ne "false") -or
    (($runningStateText -eq "true") -ne $container.WasRunning)) {
    throw "Container '$($container.Name)' changed state during confirmation. Run the backup again."
  }
}

$backupFailure = $null
$restartFailures = @()
try {
  foreach ($container in $containerStates) {
    if ($container.WasRunning) {
      Write-Host "Stopping $($container.Name)..."
      & docker stop --timeout 30 $container.Name | Out-Null
      if ($LASTEXITCODE -ne 0) {
        throw "Could not stop container '$($container.Name)'."
      }
    }
  }

  New-Item -ItemType Directory -Path $snapshotRoot -Force | Out-Null
  $completionMarker = Join-Path $snapshotRoot "BACKUP-COMPLETE.txt"
  if (Test-Path -LiteralPath $completionMarker) {
    Remove-Item -LiteralPath $completionMarker -Force
  }

  Copy-DeploymentFiles -Source $repositoryRoot -Destination $snapshotRoot `
    -RequiredFiles @(".gitignore", "README.md", "backup_container_configs.ps1") `
    -OptionalFiles @("wslconfig")

  Copy-DeploymentFiles -Source (Join-Path $repositoryRoot "immich") -Destination (Join-Path $snapshotRoot "immich") `
    -RequiredFiles @("docker-compose.yml", "hwaccel.ml.yml", "backup.ps1", "backup_external.ps1", "backup_yearly_cleanup.ps1", "README.md", ".env") `
    -OptionalFiles @()

  Copy-DeploymentFiles -Source (Join-Path $repositoryRoot "jellyfin") -Destination (Join-Path $snapshotRoot "jellyfin") `
    -RequiredFiles @("docker-compose.yml") `
    -OptionalFiles @(".env")

  Copy-DeploymentFiles -Source (Join-Path $repositoryRoot "qbittorrent") -Destination (Join-Path $snapshotRoot "qbittorrent") `
    -RequiredFiles @("docker-compose.yml") `
    -OptionalFiles @(".env")

  # Llama (WSL2 host, not a container)
  Copy-DeploymentFiles -Source (Join-Path $repositoryRoot "llama") -Destination (Join-Path $snapshotRoot "llama") `
    -RequiredFiles @("README.md", ".gitattributes", "config.yaml") `
    -OptionalFiles @()

  $llamaScriptsSource = Join-Path $repositoryRoot "llama\scripts"
  $llamaScriptsDestination = Join-Path $snapshotRoot "llama\scripts"
  New-Item -ItemType Directory -Path $llamaScriptsDestination -Force | Out-Null
  Invoke-CheckedRobocopy -Source $llamaScriptsSource -Destination $llamaScriptsDestination -Options @(
    "/MIR", "/COPY:DAT", "/R:2", "/W:5", "/ETA", "/NDL"
  )

  $llamaContinueSource = Join-Path $repositoryRoot "llama\continue"
  $llamaContinueDestination = Join-Path $snapshotRoot "llama\continue"
  New-Item -ItemType Directory -Path $llamaContinueDestination -Force | Out-Null
  Invoke-CheckedRobocopy -Source $llamaContinueSource -Destination $llamaContinueDestination -Options @(
    "/MIR", "/COPY:DAT", "/R:2", "/W:5", "/ETA", "/NDL"
  )

  Remove-ExcludedBackupFolders -Paths @(
    (Join-Path $snapshotRoot "jellyfin\config\log"),
    (Join-Path $snapshotRoot "jellyfin\config\cache"),
    (Join-Path $snapshotRoot "qbittorrent\config\.cache"),
    (Join-Path $snapshotRoot "qbittorrent\config\qBittorrent\BT_backup"),
    (Join-Path $snapshotRoot "qbittorrent\config\qBittorrent\logs")
  )

  $jellyfinDestination = Join-Path (Join-Path $snapshotRoot "jellyfin") "config"
  New-Item -ItemType Directory -Path $jellyfinDestination -Force | Out-Null
  $jellyfinOptions = @(
    "/MIR", "/COPY:DAT", "/DCOPY:DAT", "/R:2", "/W:5", "/ETA", "/NDL",
    "/XD", (Join-Path $jellyfinConfig "log"), (Join-Path $jellyfinConfig "cache")
  )
  Invoke-CheckedRobocopy -Source $jellyfinConfig -Destination $jellyfinDestination -Options $jellyfinOptions

  $qbittorrentDestination = Join-Path (Join-Path $snapshotRoot "qbittorrent") "config"
  New-Item -ItemType Directory -Path $qbittorrentDestination -Force | Out-Null
  $qbittorrentOptions = @(
    "/MIR", "/COPY:DAT", "/DCOPY:DAT", "/R:2", "/W:5", "/ETA", "/NDL",
    "/XD",
    (Join-Path $qbittorrentConfig ".cache"),
    (Join-Path $qbittorrentConfig "qBittorrent\BT_backup"),
    (Join-Path $qbittorrentConfig "qBittorrent\logs")
  )
  Invoke-CheckedRobocopy -Source $qbittorrentConfig -Destination $qbittorrentDestination -Options $qbittorrentOptions
}
catch {
  $backupFailure = $_.Exception.Message
}
finally {
  foreach ($container in $containerStates) {
    if (-not $container.WasRunning) {
      continue
    }

    $runningState = & docker inspect --format '{{.State.Running}}' $container.Name 2>$null
    if ($LASTEXITCODE -ne 0) {
      $restartFailures += "Could not verify the state of '$($container.Name)'."
      continue
    }

    if (($runningState -join "").Trim() -eq "true") {
      continue
    }

    Write-Host "Restarting $($container.Name)..."
    & docker start $container.Name 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
      $restartFailures += "Could not restart '$($container.Name)'."
    }
  }
}

if ($backupFailure) {
  $message = "Configuration backup failed: $backupFailure"
  if ($restartFailures.Count -gt 0) {
    $message += " " + ($restartFailures -join " ")
  }
  throw $message
}
if ($restartFailures.Count -gt 0) {
  throw ($restartFailures -join " ")
}

Set-Content -LiteralPath $completionMarker -Value ("Completed: " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss"))
Write-Host "Configuration backup completed: $snapshotRoot"
