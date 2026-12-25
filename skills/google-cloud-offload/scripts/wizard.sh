#!/usr/bin/env bash
# wizard.sh — Friendly one-sitting setup & OAuth wizard for google-cloud-offload.
#
# Usage:
#   wizard.sh                      # interactive setup (choose modules or All, install deps, OAuth)
#   wizard.sh --check              # non-interactive status check (AI-agent friendly)
#   wizard.sh --install-deps [all] # install missing local packages in one shot (after user approval)
#   wizard.sh --auth-gcloud        # start one-time Google Cloud browser OAuth login
#   wizard.sh --auth-drive         # start one-time Google Drive (rclone) browser OAuth setup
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

install_missing_pkgs() {
  local want_colab="$1" want_drive="$2"
  local pkgs=()
  for c in tar gzip base64; do
    has_cmd "$c" || pkgs+=("$c")
  done
  [ "$want_colab" = "1" ] && ! has_cmd python3 && pkgs+=("python3")
  [ "$want_drive" = "1" ] && ! has_cmd rclone  && pkgs+=("rclone")

  if [ "${#pkgs[@]}" -eq 0 ]; then
    echo "All required core packages are already installed."
    return 0
  fi

  echo "Installing missing packages: ${pkgs[*]}"
  if has_cmd pkg; then
    pkg install -y "${pkgs[@]}"
  elif has_cmd apt-get; then
    sudo apt-get update && sudo apt-get install -y "${pkgs[@]}"
  elif has_cmd brew; then
    brew install "${pkgs[@]}"
  else
    echo "ERROR: No supported package manager (pkg/apt-get/brew) found. Install manually: ${pkgs[*]}" >&2
    return 2
  fi
}

install_gcloud() {
  local gc
  gc="$(find_gcloud)"
  [ -n "$gc" ] && return 0
  echo "Installing Google Cloud SDK (gcloud)..."
  if has_cmd pkg; then
    has_cmd curl || pkg install -y curl
    has_cmd python3 || pkg install -y python3
  fi
  curl -sSL https://sdk.cloud.google.com | bash -s -- --disable-prompts
}

auth_gcloud() {
  local gc
  gc="$(find_gcloud)"
  if [ -z "$gc" ]; then
    echo "ERROR: gcloud is not installed. Run: wizard.sh --install-deps" >&2
    return 2
  fi
  echo "Starting Google Cloud one-time browser OAuth..."
  echo "Tap the URL shown below in your browser, sign in, and paste the verification code if prompted."
  if has_cmd termux-open-url || has_cmd xdg-open; then
    "$gc" auth login
  else
    "$gc" auth login --no-launch-browser
  fi
}

auth_drive() {
  if ! has_cmd rclone; then
    echo "ERROR: rclone is not installed. Run: wizard.sh --install-deps" >&2
    return 2
  fi
  if rclone listremotes 2>/dev/null | grep -q '^gdrive:'; then
    echo "OK: rclone remote 'gdrive:' is already configured."
    return 0
  fi
  echo "Starting Google Drive one-time browser OAuth for remote 'gdrive:'..."
  echo "A local OAuth URL (http://127.0.0.1:53682/...) will appear — tap it to authorize Drive access."
  echo "Tip: If Google shows 'Error 403: rate_limit_exceeded' (shared rclone quota),"
  echo "create a free Desktop OAuth client in Google Cloud Console and re-run with:"
  echo "  GDRIVE_CLIENT_ID=... GDRIVE_CLIENT_SECRET=... wizard.sh --auth-drive"
  local extra_args=()
  if [ -n "${GDRIVE_CLIENT_ID:-}" ] && [ -n "${GDRIVE_CLIENT_SECRET:-}" ]; then
    extra_args=(client_id="$GDRIVE_CLIENT_ID" client_secret="$GDRIVE_CLIENT_SECRET")
  fi
  # Pre-fill standard Drive scope & non-advanced config so user only clicks the browser auth link
  rclone config create gdrive drive scope=drive config_is_local=true "${extra_args[@]}"
}

case "$MODE" in
  --check)
    print_status
    echo
    echo "Non-interactive check complete."
    exit 0
    ;;
  --install-deps)
    install_missing_pkgs 1 1
    install_gcloud
    exit 0
    ;;
  --auth-gcloud)
    auth_gcloud
    exit 0
    ;;
  --auth-drive)
    auth_drive
    exit 0
    ;;
esac

print_status
echo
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

echo
read -rp "Install all missing dependencies for selected modules now? [Y/n]: " ans || ans="y"
if [[ "${ans:-y}" =~ ^[Yy]$ ]]; then
  install_missing_pkgs "$WANT_COLAB" "$WANT_DRIVE"
  if [ "$WANT_SHELL" = "1" ] || [ "$WANT_VM" = "1" ]; then
    install_gcloud
  fi
fi

GC_BIN="$(find_gcloud)"
if { [ "$WANT_SHELL" = "1" ] || [ "$WANT_VM" = "1" ]; } && [ -n "$GC_BIN" ]; then
  ACC="$("$GC_BIN" config get-value core/account 2>/dev/null | tail -1 || true)"
  if [ -z "$ACC" ]; then
    echo
    read -rp "Start one-time Google Cloud browser login now? [Y/n]: " ans || ans="y"
    [[ "${ans:-y}" =~ ^[Yy]$ ]] && auth_gcloud
  fi
fi

if [ "$WANT_DRIVE" = "1" ] && has_cmd rclone; then
  if ! rclone listremotes 2>/dev/null | grep -q '^gdrive:'; then
    echo
    read -rp "Start one-time Google Drive browser login now? [Y/n]: " ans || ans="y"
    [[ "${ans:-y}" =~ ^[Yy]$ ]] && auth_drive
  fi
fi

echo
echo "Setup complete! Quick test commands:"
[ "$WANT_SHELL" = "1" ] && echo "  bash $SCRIPT_DIR/shell.sh probe"
[ "$WANT_DRIVE" = "1" ] && echo "  bash $SCRIPT_DIR/drive.sh status"
[ "$WANT_COLAB" = "1" ] && echo "  bash $SCRIPT_DIR/colab.sh status"
[ "$WANT_VM" = "1" ]    && echo "  bash $SCRIPT_DIR/vm.sh status"
