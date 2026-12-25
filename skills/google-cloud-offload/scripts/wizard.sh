#!/usr/bin/env bash
# wizard.sh — Friendly one-sitting setup wizard for google-cloud-offload.
#
# Usage:
#   wizard.sh           # interactive setup (choose modules or "All", install deps, OAuth login)
#   wizard.sh --check   # non-interactive status check (AI-agent friendly)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-interactive}"

echo "=================================================="
echo "  Google Free-Tier Cloud Offload — Setup Wizard"
echo "=================================================="
echo

has_cmd() { command -v "$1" >/dev/null 2>&1; }

find_gcloud() {
  if has_cmd gcloud; then
    command -v gcloud
  elif [ -x "$HOME/google-cloud-sdk/bin/gcloud" ]; then
    echo "$HOME/google-cloud-sdk/bin/gcloud"
  else
    echo ""
  fi
}

print_status() {
  echo "Current environment status:"
  for c in tar gzip base64 python3 rclone; do
    if has_cmd "$c"; then
      echo "  [OK]      $c"
    else
      echo "  [MISSING] $c"
    fi
  done
  local gc
  gc="$(find_gcloud)"
  if [ -n "$gc" ]; then
    local acc
    acc="$("$gc" config get-value core/account 2>/dev/null | tail -1 || true)"
    echo "  [OK]      gcloud (account: ${acc:-not logged in})"
  else
    echo "  [MISSING] gcloud"
  fi
  if has_cmd rclone && rclone listremotes 2>/dev/null | grep -q '^gdrive:'; then
    echo "  [OK]      rclone remote 'gdrive:'"
  else
    echo "  [MISSING] rclone remote 'gdrive:'"
  fi
}

print_status
echo

if [ "$MODE" = "--check" ]; then
  echo "Non-interactive check complete."
  exit 0
fi

echo "Which modules do you want to set up?"
echo "  1) shell — Google Cloud Shell (Android builds, Compose previews)"
echo "  2) drive — Google Drive (rclone storage offload)"
echo "  3) colab — Google Colab (Python/ML notebooks)"
echo "  4) vm    — GCP Always Free e2-micro VM"
echo "  5) All of them ('Only children choose — I want it all!')"
echo
read -rp "Enter choices (e.g. 1,2 or 5 for all) [5]: " SELECTION || SELECTION="5"
SELECTION="${SELECTION:-5}"

WANT_SHELL=0; WANT_DRIVE=0; WANT_COLAB=0; WANT_VM=0
case ",$SELECTION," in
  *,5,*|*all*) WANT_SHELL=1; WANT_DRIVE=1; WANT_COLAB=1; WANT_VM=1 ;;
  *)
    [[ ",$SELECTION," == *,1,* ]] && WANT_SHELL=1
    [[ ",$SELECTION," == *,2,* ]] && WANT_DRIVE=1
    [[ ",$SELECTION," == *,3,* ]] && WANT_COLAB=1
    [[ ",$SELECTION," == *,4,* ]] && WANT_VM=1
    ;;
esac

# --- 1. Collect missing packages in one sitting ---
PKG_NEEDED=()
for c in tar gzip base64; do
  has_cmd "$c" || PKG_NEEDED+=("$c")
done
if [ "$WANT_COLAB" = "1" ] && ! has_cmd python3; then
  PKG_NEEDED+=("python3")
fi
if [ "$WANT_DRIVE" = "1" ] && ! has_cmd rclone; then
  PKG_NEEDED+=("rclone")
fi

if [ "${#PKG_NEEDED[@]}" -gt 0 ]; then
  echo
  echo "Missing packages for selected modules: ${PKG_NEEDED[*]}"
  if has_cmd pkg; then
    read -rp "Install them now with 'pkg install -y ${PKG_NEEDED[*]}'? [y/N]: " ans || ans="n"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      pkg install -y "${PKG_NEEDED[@]}"
    fi
  elif has_cmd apt-get; then
    echo "Run: sudo apt-get update && sudo apt-get install -y ${PKG_NEEDED[*]}"
  else
    echo "Please install: ${PKG_NEEDED[*]}"
  fi
fi

# --- 2. Check / install gcloud if shell or vm selected ---
GC_BIN="$(find_gcloud)"
if { [ "$WANT_SHELL" = "1" ] || [ "$WANT_VM" = "1" ]; } && [ -z "$GC_BIN" ]; then
  echo
  echo "Google Cloud SDK (gcloud) is needed for 'shell' and 'vm'."
  if has_cmd pkg; then
    read -rp "Install gcloud via Termux/official installer now? [y/N]: " ans || ans="n"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      has_cmd curl || pkg install -y curl
      has_cmd python3 || pkg install -y python3
      curl -sSL https://sdk.cloud.google.com | bash -s -- --disable-prompts
      GC_BIN="$(find_gcloud)"
    fi
  else
    echo "Install from: https://cloud.google.com/sdk/docs/install"
  fi
fi

# --- 3. One-time browser OAuth setup ---
if { [ "$WANT_SHELL" = "1" ] || [ "$WANT_VM" = "1" ]; } && [ -n "$GC_BIN" ]; then
  ACC="$("$GC_BIN" config get-value core/account 2>/dev/null | tail -1 || true)"
  if [ -z "$ACC" ]; then
    echo
    echo "No active Google Cloud account found."
    read -rp "Start one-time browser OAuth login now (gcloud auth login)? [y/N]: " ans || ans="n"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      "$GC_BIN" auth login --no-launch-browser || "$GC_BIN" auth login
    fi
  fi
fi

if [ "$WANT_DRIVE" = "1" ] && has_cmd rclone; then
  if ! rclone listremotes 2>/dev/null | grep -q '^gdrive:'; then
    echo
    echo "rclone remote 'gdrive:' is not configured yet."
    read -rp "Run one-time Google Drive OAuth setup now (rclone config create gdrive drive)? [y/N]: " ans || ans="n"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
      rclone config create gdrive drive
    fi
  fi
fi

echo
echo "Setup complete! Quick test commands:"
[ "$WANT_SHELL" = "1" ] && echo "  bash $SCRIPT_DIR/shell.sh probe"
[ "$WANT_DRIVE" = "1" ] && echo "  bash $SCRIPT_DIR/drive.sh status"
[ "$WANT_COLAB" = "1" ] && echo "  bash $SCRIPT_DIR/colab.sh status"
[ "$WANT_VM" = "1" ]    && echo "  bash $SCRIPT_DIR/vm.sh status"
