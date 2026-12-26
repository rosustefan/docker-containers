# Home Server

Docker Compose files, backup scripts and restore runbooks for the services I run on my own hardware: Immich, Jellyfin, qBittorrent and Homarr, plus a local LLM router (llama-swap) that serves Qwen models to VS Code.

The point is a setup that survives me. Every service can be rebuilt from this repository, backups run on a schedule and are checked, and no credential lives in git.

## Services

| Service | Port | Role | Folder |
|---|---|---|---|
| Immich | 2283 | Photo and video library, with its own Postgres and Redis | `immich/` |
| Jellyfin | 8096 | Media server for the living room TV | `jellyfin/` |
| qBittorrent | 8085 web UI, 39218 peers | Downloads | `qbittorrent/` |
| Homarr | 7575 | Dashboard over the lot | `homarr/` |
| llama-swap | 8080, localhost only | Model router for the local LLM | `llama/` |

## Folders

- `immich/` contains the Immich Compose files, backup scripts, and recovery notes.
- `jellyfin/` contains the Jellyfin Compose file and its local config and cache folders.
- `qbittorrent/` contains the qBittorrent Compose file and its local config folder.
- `homarr/` contains the Homarr dashboard Compose file with environment variable configuration.
- `llama/` contains the llama-swap router config, model launcher scripts, and Continue extension config. Not a container — runs on the WSL2 Ubuntu host. See `llama/README.md` for full restore instructions.
- `wslconfig` is the WSL2 settings file for the whole VM (memory, cores, swap, `sparseVhd`); copy it to `C:\Users\rosus\.wslconfig`. It covers the Docker Desktop distros and the llama distro alike.
- `hooks/pre-commit` is the gitleaks pre-commit hook, versioned so every clone gets it.
- `.gitleaks.toml` is the gitleaks config: default rules plus an allowlist for the git-ignored runtime config.

Runtime config, secrets, media, and caches are excluded from Git. The repository stores the setup files, not a full copy of service data.

## Host

Windows 11 desktop: Ryzen 5900X, RTX 4070 12 GB, 64 GB DDR4-3200. Services run in Docker Desktop; the LLM runs natively in WSL2 (Ubuntu 26.04) because llama.cpp wants the GPU and the whole 64 GB.

`.wslconfig` caps WSL at 48 GB of the 64 GB and 10 of the 24 threads, with `autoMemoryReclaim=gradual`, an 8 GB swap file on `D:`, and `sparseVhd=true`. A copy is kept in `wslconfig` at the repo root.

## The local LLM, in short

`llama-swap` sits on `127.0.0.1:8080` and starts a `llama-server` on demand, so several models share one 12 GB card. The models are Qwen3.5 35B-A3B, Qwen4 35B-A3B, Qwen3.5 9B (vision) and Qwen2.5-Coder 1.5B for autocomplete. The 35B models keep their experts on the CPU (`--n-cpu-moe 34` / `36`), which is what makes a 23 GB model usable at ~33 and ~25 tokens a second. The 1.5B coder stays resident.

Two VS Code profiles do the switching between this setup and GitHub Copilot: `switch-ai.ps1 local-ui` starts the router and opens the editor in the local profile, `copilot-ui` does the reverse.

Design notes, the numbers behind the flags, and the restore steps are in [llama/README.md](llama/README.md).

## Backups

- `immich/backup.ps1` runs weekly from Task Scheduler. It creates database dumps, copies Immich media to `E:\Immich-Backup`, and mirrors the retained database and env snapshots. The env snapshot must already exist in `M:\Immich\backup`; this script does not create it.
- `immich/backup_external.ps1` is run manually with the USB drive connected. It additively copies Immich media and mirrors the valid database and env snapshots to the selected drive.
- `immich/backup_yearly_cleanup.ps1` previews media differences by default. Use `-Apply` and confirm only after reviewing the preview.
- Run `.\backup_container_configs.ps1` manually from this folder when a brief Jellyfin and qBittorrent interruption is acceptable. The script stops those containers itself for a consistent copy, then restarts the ones that were running; do not stop them manually beforehand. It creates or updates `Docker-Containers-Backup\docker-containers` on a selected drive. Treat the copy as complete only if it contains `BACKUP-COMPLETE.txt`. The `llama/` folder and the root `wslconfig` (configs and scripts only, not model weights) are included in this rolling copy.

The rolling copy mirrors the included config folders, so files removed from those sources are removed from `docker-containers`. It also removes excluded logs, caches, and qBittorrent's `BT_backup` queue state from `docker-containers`. Previous dated snapshots are left untouched. It does not back up Jellyfin media, qBittorrent downloads, or llama model weights. Store backups securely: env files and service configs may contain credentials.

Keep the USB drive disconnected when the backup is complete, and safely eject it before unplugging.

## Test restores

A backup nobody has restored is a guess. Check the artifacts every month, restore one service every quarter.

The monthly check is read-only and takes seconds. `backup_check.ps1` looks for the completion marker, the newest Immich database dump and environment snapshot, and the media copy, and reports their age and size:

```powershell
.\backup_check.ps1                 # choose a ready drive or enter a custom location
.\backup_check.ps1 -Log            # also append a line to restore-tests.log
.\backup_check.ps1 -ConfigBackup E:\Docker-Containers-Backup\docker-containers -DumpRoot M:\Immich\backup
.\backup_check.ps1 -DestinationRoot F:\  # check both backup layouts on F: without the menu
```

It reads the `.sql.gz` dumps `backup.ps1` writes, and fails on a missing marker, a dump older than eight days, or a dump that shrank by more than 40% since the one before it. The backup runs weekly on Sunday at 22:00, so the eight-day limit means a skipped Sunday shows up on Monday morning rather than a month later. A 40 KB dump where there used to be 40 MB is the failure worth catching.

The quarterly restore brings Homarr up from the rolling copy under its own project name, so nothing collides with the live stack:

```powershell
Copy-Item E:\Docker-Containers-Backup\docker-containers $env:TEMP\restore-test -Recurse
cd $env:TEMP\restore-test\homarr
docker compose -p homarr-test up -d
# open the port from the restored compose file, confirm the dashboard loads
docker compose -p homarr-test down -v
Remove-Item $env:TEMP\restore-test -Recurse
```

The database dump goes into a scratch Postgres built from the same image Immich uses (`docker ps` shows it). The dump carries the vectorchord extension, and a plain Postgres image rejects those lines:

```powershell
docker run -d --name immich-restore-test -e POSTGRES_PASSWORD=test <immich postgres image>
7z e -y "-o$env:TEMP" M:\Immich\backup\immich-db_<date>_<time>.sql.gz
Get-Content "$env:TEMP\immich-db_<date>_<time>.sql" | docker exec -i immich-restore-test psql -U postgres -d immich
docker exec immich-restore-test psql -U postgres -d immich -c "select count(*) from assets; select count(*) from users;"
docker rm -f immich-restore-test
Remove-Item "$env:TEMP\immich-db_<date>_<time>.sql"
```

Compare the counts with the live database. Matching counts mean the dump is whole. Media needs only a spot check: open a dozen files from the backup drive, or compare `Get-ChildItem -Recurse -File | Measure-Object -Sum Length` against the live upload folder.

Once a year, restore on a clean machine: clone this repository, copy the configs from a backup, `docker compose up`. That run proves the restore steps above, which no test on the same machine can.

## Secret scanning

gitleaks checks this repository for credentials before they reach GitHub.

- `hooks/pre-commit` runs `gitleaks git --pre-commit --staged --redact --verbose` on every commit. If gitleaks is missing the hook fails instead of passing silently; install it first (`winget install --id Gitleaks.Gitleaks`, or on Linux the release binary), or bypass with `git commit --no-verify` when you know the hit is a false positive.
- `.gitleaks.toml` extends the default rules and allowlists the git-ignored runtime paths: `.env` files, `qbittorrent/config/`, `jellyfin/config/` (which includes the Moonbase plugin bundle that trips the generic-api-key rule). An allowlisted path is skipped even if it is force-added, so drop the path from the config before committing anything from there on purpose.
- Full scan:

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

## Licence

MIT — see [LICENSE](LICENSE).
