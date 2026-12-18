#!/usr/bin/env bash
exec ~/opt/llama-b13417/llama-server \
  -m ~/models/qwen2.5-coder-1.5b-instruct-q4_k_m.gguf \
  --alias qwen-coder-1.5b \
  --ctx-size 4096 \
  --n-gpu-layers 99 \
  --flash-attn on \
  "$@"
