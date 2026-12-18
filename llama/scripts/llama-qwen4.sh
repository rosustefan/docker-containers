#!/usr/bin/env bash
exec $HOME/opt/llama-b13417/llama-server \
  -m $HOME/models/qwen4/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf \
  --mmproj $HOME/models/qwen4/mmproj-F16.gguf \
  --alias qwen4-35b \
  --ctx-size 32768 \
  --n-cpu-moe 36 \
  --n-gpu-layers 99 --flash-attn on --jinja --reasoning off \
  --parallel 1 \
  "$@"
