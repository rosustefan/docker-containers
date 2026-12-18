#!/usr/bin/env bash
set -euo pipefail
exec "$HOME/opt/llama-swap" --config "$HOME/llama-swap/config.yaml" --listen 127.0.0.1:8080
