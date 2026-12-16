# Docker Containers

This repository holds the Docker Compose setup for Immich, Jellyfin, and qBittorrent.

## Folders

- `immich/` contains the Immich Compose files, backup scripts, and recovery notes.
- `jellyfin/` contains the Jellyfin Compose file and its local config and cache folders.
- `qbittorrent/` contains the qBittorrent Compose file and its local config folder.

Runtime config, secrets, media, and caches are excluded from Git. The repository stores the setup files, not a full copy of service data.

## Backups

- `immich/backup.ps1` runs weekly from Task Scheduler. It creates database dumps, copies Immich media to `E:\Immich-Backup`, and mirrors the retained database and env snapshots. The env snapshot must already exist in `M:\Immich\backup`; this script does not create it.
- `immich/backup_external.ps1` is run manually with the USB drive connected. It additively copies Immich media and mirrors the valid database and env snapshots to the selected drive.
- `immich/backup_yearly_cleanup.ps1` previews media differences by default. Use `-Apply` and confirm only after reviewing the preview.
- Run `.\backup_container_configs.ps1` manually from this folder when a brief Jellyfin and qBittorrent interruption is acceptable. The script stops those containers itself for a consistent copy, then restarts the ones that were running; do not stop them manually beforehand. It creates a dated snapshot under `Docker-Containers-Backup` on a selected drive and copies deployment files and service settings. Treat a snapshot as complete only if it contains `BACKUP-COMPLETE.txt`.

The config snapshot excludes Jellyfin logs/cache and qBittorrent's `BT_backup` queue state, logs, and cache. It does not back up Jellyfin media or qBittorrent downloads. Store backups securely: env files and service configs may contain credentials.

Test restores periodically. Keep the USB drive disconnected when the backup is complete, and safely eject it before unplugging.
