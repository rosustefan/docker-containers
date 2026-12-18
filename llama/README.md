# llama — local LLMs on the RTX 4070

Not a container. llama-swap runs on the **host** (WSL Ubuntu) and is started by a
script. A Docker attempt on 18 Dec 2026 was abandoned — second image store,
Docker Desktop cannot see `/home/sar/models`, the NVIDIA toolkit needs its own apt
repo. Do not containerise it again.

Hardware: Ryzen 5900X, RTX 4070 12 GB (12,282 MiB), 47 GB RAM, Windows 11 + WSL.

## Files

| in the repo | lives at |
|---|---|
| `config.yaml` | `~/llama-swap/config.yaml` — llama-swap router, port 8080 |
| `scripts/llama-*.sh` | `~/bin/` — one launcher per model |
| `scripts/start-llama-swap.sh` | `~/start-llama-swap.sh` — starts the router |
| `continue/config.yaml` | `C:\Users\rosus\.continue\config.yaml` — VS Code Continue, Windows build |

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

1. **WSL Ubuntu 26.04.** Confirm the GPU: `nvidia-smi`.
2. **Binaries.** Extract llama.cpp **b13417** (CUDA 13.5) into `~/opt/llama-b13417/` and llama-swap **284** to `~/opt/llama-swap`.
3. **Files.** `mkdir -p ~/bin ~/llama-swap ~/models`, copy from this repo to the paths in the table, `chmod +x ~/bin/llama-*.sh ~/start-llama-swap.sh`. Edit the `$HOME` paths inside the scripts only if the Linux user is not `sar`.
4. **Models.** Run the download commands above into `~/models/`. Keep them on the WSL ext4 disk, **not** on `/mnt/d` — mmap over the 9p bridge makes the 35 GB loads crawl.
5. **Start.** `~/start-llama-swap.sh`, then `curl -s localhost:8080/v1/models` should list the four ids.
6. **Timing.** One chat request to `qwen35-35b`: expect ~33 tok/s with the coder resident. Free VRAM should match the Routes table.
7. **Continue.** Copy `continue/config.yaml` to `C:\Users\rosus\.continue\config.yaml` — VS Code is the Windows build, so `~/.continue` in WSL is not read. Then reload the window.
8. **Extensions.** Copilot and Copilot Chat disabled, `chat.disableAIFeatures` on, `continue.enableNextEdit` off.

## Gotchas learned the hard way

- llama-swap does not expand `~` in `cmd:` — absolute paths, and `${PORT}` in the string.
- `--reasoning off` is required on Qwen3.5/Qwen4; the default thinking mode empties `content`.
- `--load-mode none` and `--n-cpu-moe 35` gave no gain — both dropped.
- The `blk.40.*` warnings on Qwen4 are its unused MTP block — harmless.
- Continue: `autocompleteOptions` must sit on the model (top-level `tabAutocompleteOptions` is ignored); Next Edit routes through the chat model and must stay off; Copilot answers first if left enabled.
- A one-layer `--n-cpu-moe` change is inside the ±1.5 tok/s noise — decide on VRAM, not tok/s.
- `apiKey: sk-local` in the Continue config is a placeholder; llama.cpp ignores it.
- **A Continue chat that has grown past the window fails with `400 request (… tokens) exceeds the available context size (…)`.** History is resent whole on every turn, so that session stays broken — open a new chat with `+`. Start a fresh chat per task and it does not come back.
- **Do not measure VRAM with back-to-back requests.** The next model starts loading before the previous one frees its memory, and the reading belongs to neither. Kill everything (`pkill -f llama-swap; sleep 2; pkill -f llama-server`), start clean, send one request, `sleep 5`, then `nvidia-smi` — and check `pgrep -af llama-server` shows exactly two processes, the coder and the one under test. An open Continue tab still holding a model gets it reloaded mid-measurement.
