#!/usr/bin/env bash
exec ~/opt/llama-b13417/llama-server \
  -m ~/models/Qwen3.5-9B-Q4_K_M.gguf --mmproj ~/models/mmproj-F16.gguf \
  --alias qwen35-9b \
  --ctx-size 16384 \
  --n-gpu-layers 99 \
  --flash-attn on --jinja \
  --reasoning off \
  "$@"
