#!/usr/bin/env bash
# wizard.sh — Interactive setup wizard for google-cloud-offload.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=================================================="
echo "  Google Free-Tier Cloud Offload — Setup Wizard"
echo "=================================================="
echo

check_cmd() {
  local cmd="$1"
  if command -v "$cmd" >/dev/null 2>&1; then
    echo "  [OK] $cmd ($(command -v "$cmd"))"
    return 0
  else
    echo "  [MISSING] $cmd"
    return 1
  fi
}

echo "1. Checking core local tools..."
check_cmd tar || true
check_cmd gzip || true
check_cmd base64 || true
check_cmd python3 || true
echo

echo "2. Checking cloud CLIs..."
HAS_GCLOUD=0
if command -v gcloud >/dev/null 2>&1 || [ -x "$HOME/google-cloud-sdk/bin/gcloud" ]; then
  echo "  [OK] gcloud"
  HAS_GCLOUD=1
else
  echo "  [MISSING] gcloud (needed for 'shell' and 'vm' modules)"
  echo "    Install: https://cloud.google.com/sdk/docs/install"
fi

HAS_RCLONE=0
if check_cmd rclone; then
  HAS_RCLONE=1
else
  echo "    Install on Termux: pkg install rclone"
fi
echo

if [ "$HAS_GCLOUD" = "1" ]; then
  GCLOUD="$(command -v gcloud || echo "$HOME/google-cloud-sdk/bin/gcloud")"
  ACC="$("$GCLOUD" config get-value core/account 2>/dev/null | tail -1 || true)"
  if [ -n "$ACC" ]; then
    echo "  [OK] gcloud active account: $ACC"
  else
    echo "  [WARN] No active gcloud account. Run: gcloud auth login"
  fi
fi

if [ "$HAS_RCLONE" = "1" ]; then
  if rclone listremotes 2>/dev/null | grep -q '^gdrive:'; then
    echo "  [OK] rclone remote 'gdrive:' configured"
  else
    echo "  [INFO] rclone remote 'gdrive:' not found. Run: rclone config (name it 'gdrive')"
  fi
fi

echo
if [ "${1:-}" = "--check" ]; then
  echo "Non-interactive check complete."
  exit 0
fi

echo "3. Available modules:"
echo "  1) shell — Google Cloud Shell (Android builds, Compose previews)"
echo "  2) drive — Google Drive (rclone push/pull/ls)"
echo "  3) colab — Google Colab (generate .ipynb from .py)"
echo "  4) vm    — GCP Always Free e2-micro VM"
echo "  5) Exit"
echo
read -rp "Select a module to test/initialize [1-5]: " choice || choice="5"
case "${choice:-5}" in
  1) bash "$SCRIPT_DIR/shell.sh" probe ;;
  2) bash "$SCRIPT_DIR/drive.sh" status ;;
  3) bash "$SCRIPT_DIR/colab.sh" status ;;
  4) bash "$SCRIPT_DIR/vm.sh" status ;;
  *) echo "Setup check complete." ;;
esac
