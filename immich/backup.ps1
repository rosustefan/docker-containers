$ErrorActionPreference = "Stop"

# --- 1. Database Dump & Validation ---
$stamp = Get-Date -Format "yyyy-MM-dd_HHmm"
$backupDir = "M:\Immich\backup"
$out = Join-Path $backupDir "immich-db_$stamp.sql.gz"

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
# To purge deleted Immich media from E:\ once a year, run a manual dry-run first with /MIR /L:
#   robocopy "M:\Immich\upload" "E:\Immich-Backup\upload" /MIR /L /XD "M:\Immich\upload\thumbs" "M:\Immich\upload\encoded-video" "M:\Immich\upload\backups" /NP /NDL
# Inspect '*EXTRA File' lines, then re-run without /L to actually remove them.
& robocopy $immichRootDir $targetMediaDir /E /COPY:DAT /DCOPY:DAT /XD "$immichRootDir\thumbs" "$immichRootDir\encoded-video" "$immichRootDir\backups" /R:2 /W:5 /NP /NFL /NDL
if ($LASTEXITCODE -ge 8) {
  Write-Error "Robocopy media sync failed with exit code $LASTEXITCODE"
  exit 1
}

# Mirror the 8 rotated DB dumps so E:\ stays in sync with M:\Immich\backup
& robocopy $backupDir $targetDbDir "immich-db_*.sql.gz" /MIR /COPY:DAT /DCOPY:DAT /R:2 /W:5 /NP /NFL /NDL
if ($LASTEXITCODE -ge 8) {
  Write-Error "Robocopy DB sync failed with exit code $LASTEXITCODE"
  exit 1
}
