$ErrorActionPreference = "Stop"

# --- 1. Database Dump & Validation ---
$stamp = Get-Date -Format "yyyy-MM-dd_HHmm"
$backupDir = "M:\Immich\backup"
$out = Join-Path $backupDir "immich-db_$stamp.sql.gz"
$envSource = Join-Path $PSScriptRoot ".env"
$envOut = Join-Path $backupDir "env_$stamp.txt"

if (-not (Test-Path -LiteralPath $envSource -PathType Leaf)) {
  Write-Warning "Immich environment snapshot source '$envSource' is missing; existing environment snapshots will be kept."
}
else {
  try {
    Copy-Item -LiteralPath $envSource -Destination $envOut -Force -ErrorAction Stop
  }
  catch {
    Write-Warning "Could not create Immich environment snapshot '$envOut': $($_.Exception.Message)"
  }
}

$maxWaitSeconds = 180
$pollInterval = 5
$elapsed = 0
$ready = $false

while ($elapsed -lt $maxWaitSeconds) {
  $status = (& docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else if .State.Running}}running{{else}}stopped{{end}}' immich_postgres 2>$null).Trim()

  if ($LASTEXITCODE -eq 0 -and ($status -eq "healthy" -or $status -eq "running")) {
    $ready = $true
    break
  }

  Start-Sleep -Seconds $pollInterval
  $elapsed += $pollInterval
}

if (-not $ready) {
  Write-Error "immich_postgres was not ready after ${maxWaitSeconds}s (last status: '$status')"
  exit 1
}

cmd /c "docker exec immich_postgres bash -c ""set -o pipefail; pg_dumpall --clean --if-exists --username=postgres | gzip"" > `"$out`""

if ($LASTEXITCODE -ne 0 -or -not (Test-Path $out) -or (Get-Item $out).Length -lt 250KB) {
  if (Test-Path $out) { Remove-Item $out -Force }
  Write-Error "Dump failed or too small - keeping old backups"
  exit 1
}

# --- 2. Local DB Retention ---
$keepBackups = 8

$backups = Get-ChildItem -Path $backupDir -Filter "immich-db_*.sql.gz" -File |
Where-Object { $_.Name -match '^immich-db_\d{4}-\d{2}-\d{2}_\d{4}\.sql\.gz$' } |
Sort-Object -Property LastWriteTime -Descending

if ($backups.Count -gt $keepBackups) {
  $backups | Select-Object -Skip $keepBackups | Remove-Item -Force
}

$envDumps = @(Get-ChildItem -Path $backupDir -Filter "env_*.txt" -File |
  Where-Object { $_.Name -match '^env_\d{4}-\d{2}-\d{2}_\d{4}\.txt$' } |
  Sort-Object -Property Name -Descending)

$keepEnvironmentSnapshots = 1
if ($envDumps.Count -gt $keepEnvironmentSnapshots) {
  $envDumps | Select-Object -Skip $keepEnvironmentSnapshots | Remove-Item -Force
  $envDumps = @($envDumps | Select-Object -First $keepEnvironmentSnapshots)
}

if ($envDumps.Count -eq 0 -or @($envDumps | Where-Object { $_.Length -eq 0 }).Count -gt 0) {
  Write-Warning "No valid environment snapshot is available; media backup will continue and existing destination snapshots will be kept."
}

# --- 3. Off-Drive Sync to E:\ ---
$immichRootDir = "M:\Immich\upload"
$targetRoot = "E:\Immich-Backup"
$targetMediaDir = Join-Path $targetRoot "upload"
$targetDbDir = Join-Path $targetRoot "db"

if (-not (Test-Path "E:\")) {
  Write-Error "Backup drive E:\ is not available - skipping off-drive sync"
  exit 1
}

# Copy library, upload, and profile folders while skipping regenerable caches and internal DB dumps
# NOTE: Uses /E (additive copy only - never deletes files from E:\).
# For a reviewed annual cleanup, use backup_yearly_cleanup.ps1; it defaults to a dry run.
& robocopy $immichRootDir $targetMediaDir /E /COPY:DAT /DCOPY:DAT /XD "$immichRootDir\thumbs" "$immichRootDir\encoded-video" "$immichRootDir\backups" /R:2 /W:5 /ETA /NDL
if ($LASTEXITCODE -ge 8) {
  Write-Error "Robocopy media sync failed with exit code $LASTEXITCODE"
  exit 1
}

# Mirror retained DB and environment snapshots so E:\ stays in sync with M:\Immich\backup
if ($envDumps.Count -gt 0 -and @($envDumps | Where-Object { $_.Length -eq 0 }).Count -eq 0) {
  & robocopy $backupDir $targetDbDir "immich-db_*.sql.gz" "env_*.txt" /MIR /COPY:DAT /DCOPY:DAT /R:2 /W:5 /ETA /NDL
}
else {
  & robocopy $backupDir $targetDbDir "immich-db_*.sql.gz" /MIR /COPY:DAT /DCOPY:DAT /R:2 /W:5 /ETA /NDL
}
if ($LASTEXITCODE -ge 8) {
  Write-Error "Robocopy DB sync failed with exit code $LASTEXITCODE"
  exit 1
}
