# Docker Containers

This repository holds the Docker Compose setup for Immich, Jellyfin, qBittorrent, and Homarr, plus a local LLM serving configuration for llama-swap.
## Folders

- `immich/` contains the Immich Compose files, backup scripts, and recovery notes.
- `jellyfin/` contains the Jellyfin Compose file and its local config and cache folders.
- `qbittorrent/` contains the qBittorrent Compose file and its local config folder.
- `homarr/` contains the Homarr dashboard Compose file with environment variable configuration.
- `llama/` contains the llama-swap router config, model launcher scripts, and Continue extension config. Not a container — runs on the WSL2 Ubuntu host. See `llama/README.md` for full restore instructions.

Runtime config, secrets, media, and caches are excluded from Git. The repository stores the setup files, not a full copy of service data.

## Backups

- `immich/backup.ps1` runs weekly from Task Scheduler. It creates database dumps, copies Immich media to `E:\Immich-Backup`, and mirrors the retained database and env snapshots. The env snapshot must already exist in `M:\Immich\backup`; this script does not create it.
- `immich/backup_external.ps1` is run manually with the USB drive connected. It additively copies Immich media and mirrors the valid database and env snapshots to the selected drive.
- `immich/backup_yearly_cleanup.ps1` previews media differences by default. Use `-Apply` and confirm only after reviewing the preview.
- Run `.\backup_container_configs.ps1` manually from this folder when a brief Jellyfin and qBittorrent interruption is acceptable. The script stops those containers itself for a consistent copy, then restarts the ones that were running; do not stop them manually beforehand. It creates or updates `Docker-Containers-Backup\docker-containers` on a selected drive. Treat the copy as complete only if it contains `BACKUP-COMPLETE.txt`. The `llama/` folder (configs and scripts only, not model weights) is included in this rolling copy.

The rolling copy mirrors the included config folders, so files removed from those sources are removed from `docker-containers`. It also removes excluded logs, caches, and qBittorrent's `BT_backup` queue state from `docker-containers`. Previous dated snapshots are left untouched. It does not back up Jellyfin media, qBittorrent downloads, or llama model weights. Store backups securely: env files and service configs may contain credentials.
Test restores periodically. Keep the USB drive disconnected when the backup is complete, and safely eject it before unplugging.
