#!/usr/bin/env bash
# wizard.sh — Friendly one-sitting setup & OAuth wizard for google-cloud-offload.
#
# Usage:
#   wizard.sh                      # interactive setup (choose modules, profile, deps, OAuth)
#   wizard.sh --help               # show usage
#   wizard.sh --check [--json]     # non-interactive status check (AI-agent friendly)
#   wizard.sh --pre-warm           # rainy-day auth insurance: refresh & verify tokens on fast Wi-Fi/4G
#   wizard.sh --set-sa-key <file>  # register GCP Service Account JSON key (zero-browser auth for vm)
#   wizard.sh --install-deps [all] # install missing local packages in one shot (after user approval)
#   wizard.sh --profile <type>     # configure cloud workload tools (android|ml-llm|scraping|general)
#   wizard.sh --auth-gcloud        # start one-time Google Cloud browser OAuth login
#   wizard.sh --auth-drive         # start one-time Google Drive (rclone) browser OAuth setup
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-interactive}"
PROFILE_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/google-cloud-offload/profile"
SA_PATH_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/google-cloud-offload/sa_key_path"
REMOTE="${GDRIVE_REMOTE:-gdrive}"

show_help() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
}

if [ "${2:-}" != "--json" ]; then
  echo "=================================================="
  echo "  Google Free-Tier Cloud Offload — Setup Wizard"
  echo "=================================================="
  echo
fi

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

drive_has_token() {
  has_cmd rclone &&
    rclone listremotes 2>/dev/null | grep -q "^${REMOTE}:" &&
    rclone config show "${REMOTE}:" 2>/dev/null | grep -qE '^[[:space:]]*token[[:space:]]*='
}

print_status_json() {
  local gc acc="" gd_ok=false sa_ok=false prof="" sa_path=""
  gc="$(find_gcloud)"
  if [ -n "$gc" ]; then
    acc="$("$gc" config get-value core/account 2>/dev/null | tail -1 || true)"
  fi
  drive_has_token && gd_ok=true
  if [ -f "$SA_PATH_FILE" ]; then
    sa_path="$(cat "$SA_PATH_FILE")"
    [ -f "$sa_path" ] && sa_ok=true
  fi
  [ -f "$PROFILE_FILE" ] && prof="$(cat "$PROFILE_FILE")"
  python3 - "$acc" "$gd_ok" "$sa_ok" "$prof" \
    "$(has_cmd tar && echo 1 || echo 0)" \
    "$(has_cmd gzip && echo 1 || echo 0)" \
    "$(has_cmd base64 && echo 1 || echo 0)" \
    "$(has_cmd python3 && echo 1 || echo 0)" \
    "$(has_cmd rclone && echo 1 || echo 0)" \
    "$([ -n "$gc" ] && echo 1 || echo 0)" <<'PY' 2>/dev/null || \
    printf '{"tools":{"tar":%s,"gzip":%s,"base64":%s,"python3":%s,"rclone":%s,"gcloud":%s},"gdrive_authorized":%s,"sa_key":%s}\n' \
      "$(has_cmd tar && echo true || echo false)" \
      "$(has_cmd gzip && echo true || echo false)" \
      "$(has_cmd base64 && echo true || echo false)" \
      "$(has_cmd python3 && echo true || echo false)" \
      "$(has_cmd rclone && echo true || echo false)" \
      "$([ -n "$gc" ] && echo true || echo false)" \
      "$gd_ok" "$sa_ok"
import json, sys
acc, gd, sa, prof, t, g, b, p, r, gc = sys.argv[1:]
print(json.dumps({
    "tools": {"tar": t == "1", "gzip": g == "1", "base64": b == "1", "python3": p == "1", "rclone": r == "1", "gcloud": gc == "1"},
    "gcloud_account": acc,
    "gdrive_authorized": gd == "true",
    "sa_key": sa == "true",
    "profile": prof,
}))
PY
}

print_status() {
  echo "Current environment status:"
  for c in tar gzip base64 curl python3 rclone; do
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
  if has_cmd rclone && rclone listremotes 2>/dev/null | grep -q "^${REMOTE}:"; then
    if drive_has_token; then
      echo "  [OK]      rclone remote '${REMOTE}:'"
    else
      echo "  [MISSING] rclone remote '${REMOTE}:' (empty/expired token — run: wizard.sh --auth-drive)"
    fi
  else
    echo "  [MISSING] rclone remote '${REMOTE}:'"
  fi
  if [ -f "$PROFILE_FILE" ]; then
    echo "  [INFO]    workload profile: $(cat "$PROFILE_FILE")"
  fi
  if [ -f "$SA_PATH_FILE" ] && [ -f "$(cat "$SA_PATH_FILE")" ]; then
    echo "  [OK]      GCP Service Account key: $(cat "$SA_PATH_FILE")"
  fi
}

pre_warm() {
  echo "Running rainy-day auth warm-up (best on fast Wi-Fi/4G)..."
  local gc ok_gc=0 ok_gd=0
  gc="$(find_gcloud)"
  if [ -n "$gc" ]; then
    if "$gc" auth print-access-token >/dev/null 2>&1; then
      echo "  [READY] gcloud token refreshed and valid."
      ok_gc=1
    else
      echo "  [NEED]  gcloud needs login -> run: wizard.sh --auth-gcloud"
    fi
  else
    echo "  [MISS]  gcloud not installed."
  fi
  if has_cmd rclone && rclone about "${REMOTE}:" >/dev/null 2>&1; then
    echo "  [READY] Google Drive ('${REMOTE}:') token refreshed and valid."
    ok_gd=1
  else
    echo "  [NEED]  Drive token missing/expired -> run: wizard.sh --auth-drive"
  fi
  if [ -f "$SA_PATH_FILE" ] && [ -f "$(cat "$SA_PATH_FILE")" ]; then
    echo "  [READY] Service Account JSON backup configured (zero-browser vm auth)."
  else
    echo "  [TIP]   Optional: add a GCP Service Account JSON key for zero-browser vm auth:"
    echo "          wizard.sh --set-sa-key /path/to/sa.json"
  fi
  echo
  if [ "$ok_gc" = "1" ] && [ "$ok_gd" = "1" ]; then
    echo "Rainy-day check: ALL core cloud tokens are warmed and ready for 2G travel!"
  else
    echo "Rainy-day check: complete the [NEED] items above while on fast network."
  fi
}

set_sa_key() {
  local key_file="${1:-}"
  [ -n "$key_file" ] || { echo "Usage: wizard.sh --set-sa-key <service-account.json>" >&2; return 2; }
  [ -f "$key_file" ] || { echo "ERROR: File not found: $key_file" >&2; return 2; }
  local abs_key
  abs_key="$(cd "$(dirname "$key_file")" && pwd)/$(basename "$key_file")"
  local gc
  gc="$(find_gcloud)"
  [ -n "$gc" ] || { echo "ERROR: gcloud not installed." >&2; return 2; }
  "$gc" auth activate-service-account --key-file="$abs_key"
  mkdir -p "$(dirname "$SA_PATH_FILE")"
  printf '%s\n' "$abs_key" > "$SA_PATH_FILE"
  echo "OK: Service Account activated and saved ($abs_key)."
}

setup_profile() {
  local prof="${1:-android}"
  case "$prof" in
    android|ml-llm|scraping|general) ;;
    *) echo "ERROR: Unknown profile '$prof' (use: android|ml-llm|scraping|general)" >&2; return 2 ;;
  esac
  mkdir -p "$(dirname "$PROFILE_FILE")"
  printf '%s\n' "$prof" > "$PROFILE_FILE"
  echo "Saved workload profile '$prof' to $PROFILE_FILE"
  local gc
  gc="$(find_gcloud)"
  if [ -n "$gc" ] && [ -n "$("$gc" config get-value core/account 2>/dev/null | tail -1 || true)" ]; then
    bash "$SCRIPT_DIR/shell.sh" setup-profile "$prof"
  else
    echo "INFO: gcloud not authenticated yet; skipping remote setup-profile (run 'shell.sh setup-profile $prof' after login)."
  fi
}

pkg_name_for() {
  local cmd="$1" pm="$2"
  case "$pm:$cmd" in
    pkg:python3) echo "python" ;;
    pkg:base64|apt:base64) echo "coreutils" ;;
    brew:python3) echo "python" ;;
    *) echo "$cmd" ;;
  esac
}

install_missing_pkgs() {
  local want_colab="$1" want_drive="$2"
  local pm="" cmds=(tar gzip base64 curl)
  if has_cmd pkg; then pm="pkg"
  elif has_cmd apt-get; then pm="apt"
  elif has_cmd brew; then pm="brew"
  fi

  [ "$want_colab" = "1" ] && cmds+=(python3)
  [ "$want_drive" = "1" ] && cmds+=(rclone)

  local pkgs=() seen=""
  for c in "${cmds[@]}"; do
    if ! has_cmd "$c"; then
      local p
      p="$(pkg_name_for "$c" "${pm:-pkg}")"
      case " $seen " in *" $p "*) continue ;; esac
      pkgs+=("$p")
      seen="$seen $p"
    fi
  done

  if [ "${#pkgs[@]}" -eq 0 ]; then
    echo "All required core packages are already installed."
    return 0
  fi

  echo "Installing missing packages: ${pkgs[*]}"
  case "$pm" in
    pkg) pkg install -y "${pkgs[@]}" ;;
    apt)
      if [ "$(id -u)" -eq 0 ]; then
        apt-get update && apt-get install -y "${pkgs[@]}"
      elif has_cmd sudo; then
        sudo apt-get update && sudo apt-get install -y "${pkgs[@]}"
      else
        echo "ERROR: Run as root or install manually: apt-get install -y ${pkgs[*]}" >&2
        return 2
      fi
      ;;
    brew) brew install "${pkgs[@]}" ;;
    *)
      echo "ERROR: No supported package manager (pkg/apt-get/brew) found. Install manually: ${pkgs[*]}" >&2
      return 2
      ;;
  esac
}

install_gcloud() {
  local gc
  gc="$(find_gcloud)"
  [ -n "$gc" ] && return 0
  echo "Installing Google Cloud SDK (gcloud)..."
  install_missing_pkgs 1 0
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
  local has_remote=0 has_token=0
  if rclone listremotes 2>/dev/null | grep -q "^${REMOTE}:"; then
    has_remote=1
    drive_has_token && has_token=1
  fi
  if [ "$has_remote" = "1" ] && [ "$has_token" = "1" ] && [ -z "${GDRIVE_CLIENT_ID:-}" ]; then
    echo "OK: rclone remote '${REMOTE}:' is already configured and authorized."
    return 0
  fi
  if [ -n "${GDRIVE_CLIENT_ID:-}" ] && [ -z "${GDRIVE_CLIENT_SECRET:-}" ]; then
    echo "ERROR: GDRIVE_CLIENT_ID is set without GDRIVE_CLIENT_SECRET." >&2
    return 2
  fi
  echo "Starting Google Drive one-time browser OAuth for remote '${REMOTE}:'..."
  echo "A local OAuth URL (http://127.0.0.1:53682/...) will appear — tap it to authorize Drive access."
  echo "Tip: If Google shows 'Error 403: rate_limit_exceeded' (shared rclone quota),"
  echo "create a free Desktop OAuth client in Google Cloud Console and re-run with:"
  echo "  GDRIVE_CLIENT_ID=... GDRIVE_CLIENT_SECRET=... wizard.sh --auth-drive"
  local extra_args=()
  if [ -n "${GDRIVE_CLIENT_ID:-}" ] && [ -n "${GDRIVE_CLIENT_SECRET:-}" ]; then
    extra_args=(client_id="$GDRIVE_CLIENT_ID" client_secret="$GDRIVE_CLIENT_SECRET")
  fi
  if [ "$has_remote" = "1" ]; then
    rclone config update "$REMOTE" scope=drive config_is_local=true ${extra_args[@]+"${extra_args[@]}"}
  else
    rclone config create "$REMOTE" drive scope=drive config_is_local=true ${extra_args[@]+"${extra_args[@]}"}
  fi
}

case "$MODE" in
  --help|-h)
    show_help
    exit 0
    ;;
  --check)
    if [ "${2:-}" = "--json" ]; then
      print_status_json
      exit 0
    fi
    print_status
    echo
    echo "Non-interactive check complete."
    exit 0
    ;;
  --pre-warm)
    pre_warm
    exit 0
    ;;
  --set-sa-key)
    set_sa_key "${2:-}"
    exit $?
    ;;
  --install-deps)
    install_missing_pkgs 1 1
    install_gcloud
    exit 0
    ;;
  --profile)
    setup_profile "${2:-android}"
    exit $?
    ;;
  --auth-gcloud)
    auth_gcloud
    exit 0
    ;;
  --auth-drive)
    auth_drive
    exit 0
    ;;
  interactive) ;;
  *)
    echo "ERROR: Unknown option '$MODE'. Run: wizard.sh --help" >&2
    exit 2
    ;;
esac

print_status
echo
echo "Which modules do you want to set up?"
echo "  1) shell — Google Cloud Shell (no card needed — Android builds, CLI)"
echo "  2) drive — Google Drive (no card needed — rclone storage offload)"
echo "  3) colab — Google Colab (no card needed — Python/ML notebooks)"
echo "  4) vm    — GCP Always Free e2-micro VM (requires GCP card verification once)"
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
  if ! drive_has_token; then
    echo
    read -rp "Start one-time Google Drive browser login now? [Y/n]: " ans || ans="y"
    [[ "${ans:-y}" =~ ^[Yy]$ ]] && auth_drive
  fi
fi

echo
echo "What do you usually code? (pre-installs recommended cloud tools):"
echo "  1) android  — Android SDK, platform-tools & Compose preview CLI"
echo "  2) ml-llm   — Python venv + huggingface_hub, datasets, transformers"
echo "  3) scraping — Python venv + httpx, beautifulsoup4, lxml"
echo "  4) general  — Skip extra cloud setup (check CLI basics only)"
read -rp "Choose profile [1-4, or Enter to skip]: " pchoice || pchoice=""
case "${pchoice:-}" in
  1|android)  setup_profile android ;;
  2|ml-llm)   setup_profile ml-llm ;;
  3|scraping) setup_profile scraping ;;
  4|general)  setup_profile general ;;
esac

echo
echo "Setup complete! Quick test commands:"
if [ "$WANT_SHELL" = "1" ]; then echo "  bash $SCRIPT_DIR/shell.sh probe"; fi
if [ "$WANT_DRIVE" = "1" ]; then echo "  bash $SCRIPT_DIR/drive.sh status"; fi
if [ "$WANT_COLAB" = "1" ]; then echo "  bash $SCRIPT_DIR/colab.sh status"; fi
if [ "$WANT_VM" = "1" ];    then echo "  bash $SCRIPT_DIR/vm.sh status"; fi
exit 0
