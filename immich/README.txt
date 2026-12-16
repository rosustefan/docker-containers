## Backup Maintenance & Annual Cleanup

The automated `backup.ps1` task runs weekly (Sundays at 3:00 AM) and uses `robocopy /E` for `M:\Immich\upload` -> `E:\Immich-Backup\upload`. Because `/E` is additive-only, photos and videos deleted from Immich are intentionally kept on `E:\` as a safety net against accidental deletion.

### Annual Cleanup of Deleted Media on `E:\`

Once a year (or when reclaiming space on `E:\`), manually prune deleted media in two steps:

1. **Dry run (preview only — modifies nothing):**
   ```powershell
   robocopy "M:\Immich\upload" "E:\Immich-Backup\upload" /MIR /L /XD "M:\Immich\upload\thumbs" "M:\Immich\upload\encoded-video" "M:\Immich\upload\backups" /NP /NDL
   ```
   Review every line marked `*EXTRA File` in the output to verify those files were intentionally deleted from Immich.

2. **Execute cleanup (deletes `*EXTRA File` items from `E:\`):**
   ```powershell
   robocopy "M:\Immich\upload" "E:\Immich-Backup\upload" /MIR /XD "M:\Immich\upload\thumbs" "M:\Immich\upload\encoded-video" "M:\Immich\upload\backups" /NP /NDL
   ```

> **Important:** Always keep the `/XD` exclusions (`thumbs`, `encoded-video`, `backups`) when running `/MIR` manually so regenerable cache folders are not copied onto `E:\`.



## Disaster Recovery (Full Restore)

Follow these steps to restore Immich from `E:\Immich-Backup` onto a fresh or wiped Windows Docker installation (`D:\docker_containers\immich`).

### 1. Restore Media Files

Ensure the target upload directory (`M:\Immich\upload`) is empty or ready, then copy the backed-up `library`, `upload`, and `profile` folders from `E:\`:

```powershell
robocopy "E:\Immich-Backup\upload" "M:\Immich\upload" /E /COPY:DAT /DCOPY:DAT /R:2 /W:5 /NP /NFL /NDL
```

*(Note: `thumbs` and `encoded-video` were excluded from backups and will be regenerated automatically by Immich's background jobs after startup.)*

### 2. Start PostgreSQL Only

Navigate to your Immich Compose directory, ensure no stale database volume exists if doing a clean restore, and start **only** the database container first:

```powershell
cd D:\docker_containers\immich
docker compose down -v
docker compose create
docker start immich_postgres
```

Wait ~10 seconds until `docker inspect -f '{{.State.Health.Status}}' immich_postgres` returns `healthy`.

### 3. Import the Compressed Database Dump

Pick the `.sql.gz` snapshot you want to restore from `E:\Immich-Backup\db` (or `M:\Immich\backup`) and pipe it directly into `immich_postgres`:

```powershell
$dumpFile = "E:\Immich-Backup\db\immich-db_YYYY-MM-DD_HHMM.sql.gz"
cmd /c "type `"$dumpFile`" | docker exec -i immich_postgres bash -c ""gunzip | sed 's/SELECT pg_catalog.set_config(\x27search_path\x27, \x27\x27, false);/SELECT pg_catalog.set_config(\x27search_path\x27, \x27public, pg_catalog\x27, true);/g' | psql --dbname=postgres --username=postgres"""
```

*(Note: The `sed` replacement prevents PostgreSQL `vector` extension schema lookup errors during `pg_dumpall` restores.)*

### 4. Start Remaining Immich Containers & Regenerate Caches

Bring up the rest of the Immich stack:

```powershell
docker compose up -d
```

Once the web UI is reachable:
1. Log in with your existing admin account.
2. Go to **Administration → Jobs** and trigger **Generate Thumbnails** and **Transcode Videos** (for missing items) to rebuild the excluded cache folders.
