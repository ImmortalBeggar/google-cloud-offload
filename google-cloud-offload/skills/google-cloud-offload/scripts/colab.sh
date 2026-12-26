#!/usr/bin/env bash
# colab.sh — Package Python scripts into Google Colab notebooks and optionally push to Drive.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTION="${1:-status}"
shift || true

case "$ACTION" in
  status)
    if command -v python3 >/dev/null 2>&1; then
      echo "OK: python3 available for notebook generation."
      if command -v rclone >/dev/null 2>&1 && rclone listremotes 2>/dev/null | grep -q "^${GDRIVE_REMOTE:-gdrive}:"; then
        echo "OK: rclone Drive remote ready for 'colab.sh push'."
      else
        echo "INFO: configure rclone ('gdrive:') to enable 'colab.sh push'."
      fi
    else
      echo "ERROR: python3 not found." >&2
      exit 2
    fi
    ;;
  new-notebook)
    USE_GPU=0
    ARGS=()
    for a in "$@"; do
      if [ "$a" = "--gpu" ]; then USE_GPU=1; else ARGS+=("$a"); fi
    done
    PY_FILE="${ARGS[0]:?Usage: colab.sh new-notebook [--gpu] <script.py> [output.ipynb]}"
    [ -f "$PY_FILE" ] || { echo "ERROR: file not found: $PY_FILE" >&2; exit 2; }
    OUT_FILE="${ARGS[1]:-${PY_FILE%.py}.ipynb}"
    mkdir -p "$(dirname "$OUT_FILE")"
    python3 - "$PY_FILE" "$OUT_FILE" "$USE_GPU" <<'PY'
import json, sys

src_path, out_path, use_gpu = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
with open(src_path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines(keepends=True)

meta = {
    "colab": {"provenance": []},
    "kernelspec": {"name": "python3", "display_name": "Python 3"},
}
if use_gpu:
    meta["accelerator"] = "GPU"

nb = {
    "nbformat": 4,
    "nbformat_minor": 0,
    "metadata": meta,
    "cells": [
        {
            "cell_type": "code",
            "execution_count": None,
            "metadata": {},
            "outputs": [],
            "source": lines,
        }
    ],
}

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(nb, f, indent=2)
print(f"Created Colab notebook: {out_path} (gpu={use_gpu})")
PY
    ;;
  push)
    USE_GPU=""
    ARGS=()
    for a in "$@"; do
      if [ "$a" = "--gpu" ]; then USE_GPU="--gpu"; else ARGS+=("$a"); fi
    done
    INPUT="${ARGS[0]:?Usage: colab.sh push [--gpu] <script.py|notebook.ipynb> [remote_dir]}"
    [ -f "$INPUT" ] || { echo "ERROR: file not found: $INPUT" >&2; exit 2; }
    REMOTE_DIR="${ARGS[1]:-antigem-offload/colab}"
    if [[ "$INPUT" == *.py ]]; then
      NB_FILE="${INPUT%.py}.ipynb"
      "$0" new-notebook ${USE_GPU:+"$USE_GPU"} "$INPUT" "$NB_FILE"
    else
      NB_FILE="$INPUT"
    fi
    bash "$SCRIPT_DIR/drive.sh" push "$NB_FILE" "$REMOTE_DIR"
    echo "Open in Google Drive -> Right-click -> Open with -> Google Colaboratory"
    ;;
  *)
    echo "Usage: colab.sh {status|new-notebook [--gpu] <script.py> [out.ipynb]|push [--gpu] <file> [remote_dir]}" >&2
    exit 1
    ;;
esac
