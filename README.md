# Docker Containers

This repository holds the Docker Compose setup for Immich, Jellyfin, qBittorrent, and Homarr, plus a local LLM serving configuration for llama-swap.

## Folders

- `immich/` contains the Immich Compose files, backup scripts, and recovery notes.
- `jellyfin/` contains the Jellyfin Compose file and its local config and cache folders.
- `qbittorrent/` contains the qBittorrent Compose file and its local config folder.
- `homarr/` contains the Homarr dashboard Compose file with environment variable configuration.
- `llama/` contains the llama-swap router config, model launcher scripts, and Continue extension config. Not a container — runs on the WSL2 Ubuntu host. See `llama/README.md` for full restore instructions.
- `hooks/pre-commit` is the gitleaks pre-commit hook, versioned so every clone gets it.
- `.gitleaks.toml` is the gitleaks config: default rules plus an allowlist for the git-ignored runtime config.

Runtime config, secrets, media, and caches are excluded from Git. The repository stores the setup files, not a full copy of service data.

## Backups

- `immich/backup.ps1` runs weekly from Task Scheduler. It creates database dumps, copies Immich media to `E:\Immich-Backup`, and mirrors the retained database and env snapshots. The env snapshot must already exist in `M:\Immich\backup`; this script does not create it.
- `immich/backup_external.ps1` is run manually with the USB drive connected. It additively copies Immich media and mirrors the valid database and env snapshots to the selected drive.
- `immich/backup_yearly_cleanup.ps1` previews media differences by default. Use `-Apply` and confirm only after reviewing the preview.
- Run `.\backup_container_configs.ps1` manually from this folder when a brief Jellyfin and qBittorrent interruption is acceptable. The script stops those containers itself for a consistent copy, then restarts the ones that were running; do not stop them manually beforehand. It creates or updates `Docker-Containers-Backup\docker-containers` on a selected drive. Treat the copy as complete only if it contains `BACKUP-COMPLETE.txt`. The `llama/` folder (configs and scripts only, not model weights) is included in this rolling copy.

The rolling copy mirrors the included config folders, so files removed from those sources are removed from `docker-containers`. It also removes excluded logs, caches, and qBittorrent's `BT_backup` queue state from `docker-containers`. Previous dated snapshots are left untouched. It does not back up Jellyfin media, qBittorrent downloads, or llama model weights. Store backups securely: env files and service configs may contain credentials.
Test restores periodically. Keep the USB drive disconnected when the backup is complete, and safely eject it before unplugging.

## Secret scanning

gitleaks checks this repository for credentials before they reach GitHub, and this repo is meant to be safe to make public.

- `hooks/pre-commit` runs `gitleaks git --pre-commit --staged --redact --verbose` on every commit. If gitleaks is missing the hook fails instead of passing silently; install it first (`winget install --id Gitleaks.Gitleaks`, or on Linux the release binary), or bypass with `git commit --no-verify` when you know the hit is a false positive.
- `.gitleaks.toml` extends the default rules and allowlists the git-ignored runtime paths: `.env` files, `qbittorrent/config/`, `jellyfin/config/` (which includes the Moonbase plugin bundle that trips the generic-api-key rule). An allowlisted path is skipped even if it is force-added, so drop the path from the config before committing anything from there on purpose.
- Full scan before making the repo public:

```powershell
gitleaks dir . --no-banner                        # what is on disk
gitleaks git . --no-banner --log-opts="--all"     # every commit, every branch
```

A finding in the history is not fixed by deleting the file in a later commit: rotate the credential first, then rewrite history with `git filter-repo`.

## Restore on a new machine

```powershell
git clone https://github.com/rosustefan/docker-containers.git
cd docker-containers
git config core.hooksPath hooks
```

On Linux/macOS add `chmod +x hooks/pre-commit` — the executable bit does not survive a commit made on Windows. `git config core.hooksPath` is local to the clone and must be run once after every clone; git does not run repo hooks by default.
