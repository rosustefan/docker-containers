# llama — local LLMs on the RTX 4070

Not a container. llama-swap runs on the **host** (WSL Ubuntu) and is started by a
script. A Docker attempt on 18 Dec 2026 was abandoned — second image store,
Docker Desktop cannot see `/home/sar/models`, the NVIDIA toolkit needs its own apt
repo. Do not containerise it again.

Hardware: Ryzen 5900X, RTX 4070 12 GB (12,282 MiB), 64 GB DDR4-3200 (4x16), Windows 11 + WSL.
WSL is capped by `wslconfig` at 48 GB, so `free -h` inside it reports ~47Gi total - that is the cap, not the machine.

## Files

| in the repo | lives at |
|---|---|
| `config.yaml` | `~/llama-swap/config.yaml` — llama-swap router, port 8080 |
| `scripts/llama-*.sh` | `~/bin/` — one launcher per model |
| `scripts/start-llama-swap.sh` | `~/start-llama-swap.sh` — starts the router |
| `continue/config.yaml` | `C:\Users\rosus\.continue\config.yaml` — VS Code Continue, Windows build |
| `scripts/switch-ai.ps1` | `D:\docker-containers\llama\scripts\` — switch local / Copilot |
| `vscode-profiles/*.code-profile` | `D:\docker-containers\llama\vscode-profiles\` — the two VS Code profiles, exported |
| `wslconfig` | `C:\Users\rosus\.wslconfig` — WSL memory settings: 48 GB cap of the 64 GB, 10 cores, autoMemoryReclaim=gradual |

Not in the repo: `~/llama-swap/config.docker.yaml` (abandoned Docker attempt) and
`config.yaml.bak.*` backups stay on the machine only.

Binaries — `~/opt/`, ~2 GB with the tarballs, re-download:
- `~/opt/llama-b13417/` — llama.cpp **b13417**, CUDA 13.5 build (`llama-b13417-bin-ubuntu-cuda-13.5-x64.tar.gz`, plus the `cudart-` archive beside it)
- `~/opt/llama-swap` — llama-swap build 284 (`llama-swap_284_linux_amd64.tar.gz`)

## Models — `~/models/`, ~64 GB, never in git

| file | size | source |
|---|---|---|
| `Qwen3.5-35B-A3B-Q4_K_M.gguf` | 21 GB | `unsloth/Qwen3.5-35B-A3B-GGUF` |
| `Qwen3.5-9B-Q4_K_M.gguf` | 5.3 GB | `unsloth/Qwen3.5-9B-GGUF` |
| `mmproj-F16.gguf` | 876 MB | `unsloth/Qwen3.5-9B-GGUF` — vision projector for the 9B |
| `qwen2.5-coder-1.5b-instruct-q4_k_m.gguf` | 1.1 GB | `Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF` |
| `qwen4/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf` | 23.66 GB | `unsloth/Qwen4-35B-A3B-GGUF` |
| `qwen4/UD-Q4_K_M/…-00002-of-00002.gguf` | 11.52 GB | same repo — split GGUF, point `-m` at part 1 |
| `qwen4/mmproj-F16.gguf` | 858 MB | same repo |

Download commands:

```bash
cd ~/models
hf download unsloth/Qwen3.5-35B-A3B-GGUF --include "Qwen3.5-35B-A3B-Q4_K_M.gguf" --local-dir .
hf download unsloth/Qwen3.5-9B-GGUF --include "Qwen3.5-9B-Q4_K_M.gguf" --include "mmproj-F16.gguf" --local-dir .
hf download Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF --include "qwen2.5-coder-1.5b-instruct-q4_k_m.gguf" --local-dir .
mkdir -p qwen4 && hf download unsloth/Qwen4-35B-A3B-GGUF --include "UD-Q4_K_M/*" --include "mmproj-F16.gguf" --local-dir qwen4
```

## Routes and roles

Set 18 Dec 2026; every figure is measured with `qwen-coder-1.5b` resident.

| id | model | flags | ctx | tok/s | free VRAM |
|---|---|---|---|---|---|
| `qwen35-35b` | Qwen3.5-35B-A3B | `--n-cpu-moe 34` | 40960 | ~33 | 1,862 MiB |
| `qwen4-35b` | Qwen4-35B-A3B | `--n-cpu-moe 36` | 40960 | ~24.5 | 836 MiB |
| `qwen35-9b` | Qwen3.5-9B | `--mmproj mmproj-F16.gguf` | 32768 | — | 987 MiB |
| `qwen-coder-1.5b` | Qwen2.5-Coder-1.5B | none | 4096 | — | resident, ~500 MiB |

- `qwen35-35b` — text-only daily chat.
- `qwen4-35b` — vision, long context; 1M native but kept at 40K.
- `qwen35-9b` — vision, dense, in the same swap group.
- `qwen-coder-1.5b` — autocomplete, outside the group so it is never evicted.

All four via `http://127.0.0.1:8080/v1/chat/completions`, model name in the body
(the `/<model>/v1/...` path 404s).

## Context windows — why the numbers differ

llama-server reserves the whole KV cache at startup, so free VRAM does not fall as
the prompt grows. Raising `--ctx-size` costs roughly **50 KiB of KV per token on
the 9B** and **33 KiB on Qwen4**, i.e. ~400 MiB per 8K.

The 9B is the heaviest per token despite being the smallest model: it is dense and
fully offloaded (5.3 GB of weights on the GPU, fat KV heads), while the 35B-A3B
keeps its experts on the CPU. That is why its window stays at 32K and the others
have 40K — and why it went from 798 MiB free at 40960 to 987 at 32768.

The coder gets 4096: autocomplete sends a few hundred tokens of file context and
never accumulates history. Raise it and you only reserve VRAM.

To change a window, edit the number in `~/bin/llama-*.sh`, restart llama-swap,
then **measure** — see the measuring gotcha below.

## Restore, in order

1. **WSL Ubuntu 26.04.** Copy `wslconfig` to `C:\Users\rosus\.wslconfig`, then `wsl --shutdown` so WSL reloads it. Confirm the GPU: `nvidia-smi`.
2. **Binaries.** Extract llama.cpp **b13417** (CUDA 13.5) into `~/opt/llama-b13417/` and llama-swap **284** to `~/opt/llama-swap`.
3. **Files.** `mkdir -p ~/bin ~/llama-swap ~/models`, copy from this repo to the paths in the table, `chmod +x ~/bin/llama-*.sh ~/start-llama-swap.sh`. Edit the `$HOME` paths inside the scripts only if the Linux user is not `sar`.
4. **Models.** Run the download commands above into `~/models/`. Keep them on the WSL ext4 disk, **not** on `/mnt/d` — mmap over the 9p bridge makes the 35 GB loads crawl.
5. **Start.** `~/start-llama-swap.sh`, then `curl -s localhost:8080/v1/models` should list the four ids.
6. **Timing.** One chat request to `qwen35-35b`: expect ~33 tok/s with the coder resident. Free VRAM should match the Routes table.
7. **Continue.** Copy `continue/config.yaml` to `C:\Users\rosus\.continue\config.yaml` — VS Code is the Windows build, so `~/.continue` in WSL is not read. Then reload the window.
8. **VS Code profiles.** `Profiles: Import Profile` for both `.code-profile` files, then check the states by hand (Copilot Chat disabled, Continue enabled, `chat.disableAIFeatures` on, `continue.enableNextEdit` off in `llama-local-ai`) — see 'Switching between local and Copilot'.

## Gotchas learned the hard way

- llama-swap does not expand `~` in `cmd:` — absolute paths, and `${PORT}` in the string.
- `--reasoning off` is required on Qwen3.5/Qwen4; the default thinking mode empties `content`.
- `--load-mode none` and `--n-cpu-moe 35` gave no gain — both dropped.
- The `blk.40.*` warnings on Qwen4 are its unused MTP block — harmless.
- Continue: `autocompleteOptions` must sit on the model (top-level `tabAutocompleteOptions` is ignored); Next Edit routes through the chat model and must stay off; Copilot answers first if left enabled.
- A one-layer `--n-cpu-moe` change is inside the ±1.5 tok/s noise — decide on VRAM, not tok/s.
- `apiKey: sk-local` in the Continue config is a placeholder; llama.cpp ignores it.
- **A Continue chat that has grown past the window fails with `400 request (… tokens) exceeds the available context size (…)`.** History is resent whole on every turn, so that session stays broken — open a new chat with `+`. Start a fresh chat per task and it does not come back.
- **`switch-ai.ps1` and quoting.** PowerShell 5.1 strips double quotes when it hands a string to `wsl.exe`, so the bash command arrives mangled (`syntax error: unexpected end of file from \`if'`). Keep the WSL command strings free of `"`. And `pgrep -f llama-swap` matches the very `bash -lc` that carries the command (its line holds `$HOME/start-llama-swap.sh`), so the script reports "already running" forever - use `pgrep -x llama-swap`; for `llama-server` use the bracket trick `llama[-]server`.
- **Do not measure VRAM with back-to-back requests.** The next model starts loading before the previous one frees its memory, and the reading belongs to neither. Kill everything (`pkill -f llama-swap; sleep 2; pkill -f llama-server`), start clean, send one request, `sleep 5`, then `nvidia-smi` — and check `pgrep -af llama-server` shows exactly two processes, the coder and the one under test. An open Continue tab still holding a model gets it reloaded mid-measurement.

## Switching between local and Copilot

Nothing was uninstalled. Copilot Chat stays installed and merely
**disabled**, so going back is enabling it and disabling Continue.

The two VS Code profiles are called **llama-local-ai** and **github-copilot-ai**
(ids `llama-local-ai` and `github-copilot-ai`). A profile switches extensions
and settings; it does not start or stop processes in WSL.

| | github-copilot-ai | llama-local-ai |
|---|---|---|
| GitHub Copilot Chat (extension; there is no separate Copilot one) | enabled | disabled |
| Continue (extension) | disabled | enabled |
| `chat.disableAIFeatures` | off | on |
| `continue.enableNextEdit` | — | off |
| WSL llama-swap | stopped | running (`~/start-llama-swap.sh`) |

### Setting up the profiles (once, ~10 minutes)

Start in **llama-local-ai**, since that is the state you are in now.

1. **llama-local-ai.** Ctrl+Shift+P -> `Profiles: Create Profile` ->
   name `llama-local-ai` -> "Create from Current Profile".
   Then Ctrl+Shift+P -> `Profiles: Export Profile` -> save as
   `llama-local-ai.code-profile`.
2. **github-copilot-ai.** Ctrl+Shift+P -> `Profiles: Create Profile` ->
   name `github-copilot-ai` -> "Create from Current Profile" again.
   * Ctrl+Shift+X -> GitHub Copilot Chat -> Enable (if it says Enable)
   * Continue -> Disable
   * Ctrl+, -> `chat.disableAIFeatures` -> untick; `continue.enableNextEdit` -> untick
   * Ctrl+Shift+P -> `Developer: Reload Window`
   * Ctrl+Shift+P -> `Profiles: Export Profile` -> `github-copilot-ai.code-profile`
3. **Back to llama-local-ai.** Click the profile icon (bottom-left of the
   activity bar) -> pick `llama-local-ai` -> reload when asked.
4. Shortcuts - only partly possible. VS Code ignores the `args.id`, so
   `workbench.profiles.actions.switchProfile` always opens the profile picker.
   Bind it if you like (Ctrl+Alt+1, then arrow + Enter), or skip the binding
   and hover the profile icon instead. To get a one-click switch, let the
   script open the window:

```powershell
.\switch-ai.ps1 local-ui      # starts llama-swap, opens VS Code in llama-local-ai
.\switch-ai.ps1 copilot-ui    # stops llama-swap, opens VS Code in github-copilot-ai
```

   Both call `code --profile <name>`; the `code` CLI is on PATH when VS Code
   was installed with "Add to PATH" (default).

5. Put `switch-ai.ps1` in `llama\scripts\` in the backup repo (next to the
   llama-*.sh copies) and both `.code-profile` files in `llama\vscode-profiles\`.

### Daily use

```powershell
.\switch-ai.ps1 local-ui      # llama-swap up, VS Code opens in llama-local-ai
.\switch-ai.ps1 copilot-ui    # llama-swap down, VS Code opens in github-copilot-ai
.\switch-ai.ps1 status        # processes, models on :8080, VRAM
.\switch-ai.ps1 -Help         # or -h, or no argument: usage
```

`local` and `copilot` are the same without opening a window - use them when a
VS Code window in the right profile is already open. Without the script the
two bash lines (`~/start-llama-swap.sh`, `pkill -f llama-swap; pkill -f llama-server`)
plus picking the profile by hand do the same.

### Why the extension toggles and not a Copilot snooze

A snooze does not survive a window reload, and while Copilot is enabled it
answers inline suggestions first: VS Code shows the first provider that
responds, so Continue is never called and its Console logs no `Fim` rows.

### When going back to Copilot

- Copilot Free is the home seat: 2,000 completions a month and a small chat /
  agent allowance. Agent mode and the model picker are narrower than a paid
  seat; Pro is $10/mo if the ceiling bites (`github-copilot-pro-optional`).
- The local models stay on disk (~64 GB) and cost nothing while off.
