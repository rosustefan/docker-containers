#!/usr/bin/env bash
exec ~/opt/llama-b13417/llama-server \
  -m ~/models/Qwen3.5-35B-A3B-Q4_K_M.gguf \
  --alias qwen35-35b \
  --ctx-size 32768 \
  --n-gpu-layers 99 --n-cpu-moe 34 \
  --flash-attn on --jinja \
  --reasoning off \
  "$@"
