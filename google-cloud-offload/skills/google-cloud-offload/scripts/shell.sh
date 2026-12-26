#!/usr/bin/env bash
# shell.sh — build an Android project on Google Cloud Shell via gcloud ssh tunnel.
#
# Usage (from project root, or --project <dir>):
#   shell.sh probe
#   shell.sh setup
#   shell.sh setup-profile <android|ml-llm|scraping|general>
#   shell.sh accounts               # list authenticated gcloud accounts
#   shell.sh build-debug
#   shell.sh build-release          # needs ALLOW_REMOTE_KEYSTORE=1
#   shell.sh fetch-latest           # recover log + APK after a 2G SSH drop
#   shell.sh find-pull <name> [dir] # search ~ and /tmp on Cloud Shell and pull match
#   shell.sh preview --list
#   shell.sh preview --fqn=<Fqn> [--variant=:app]
#   shell.sh custom <gradle args...>
#   shell.sh stop                   # kill stuck local cloud-shell ssh processes (saves battery & quota)
#   shell.sh clean-remote
#
# Env overrides:
#   GSHELL_ACCOUNT       gcloud account (default: gcloud config core/account)
#   ANDROID_PLATFORM     auto-detected from build.gradle(.kts), fallback android-35
#   ANDROID_BUILD_TOOLS  auto-detected from build.gradle(.kts), fallback 35.0.0
#   ANDROID_CMDLINE_ZIP  commandlinetools zip URL
#   ALLOW_REMOTE_KEYSTORE=1  upload keystore/ + keystore.properties for build-release
set -euo pipefail

ROOT="$PWD"
ACTION=""
if [ "${1:-}" = "--project" ]; then
  ROOT="$2"; shift 2
fi
ACTION="${1:-probe}"
shift || true

PROJECT_NAME="$(basename "$ROOT")"
SAFE_NAME="$(printf '%s' "$PROJECT_NAME" | tr -c 'A-Za-z0-9_.-' '_')"
REMOTE_BASE="/tmp/rmt/$SAFE_NAME"
REMOTE_SDK="/tmp/android-sdk"
REMOTE_GRADLE_HOME="/tmp/gradle-home"
LOCAL_OUT="$ROOT/build/remote-outputs"

GCLOUD="${GCLOUD_BIN:-$(command -v gcloud || true)}"
[ -x "$GCLOUD" ] || GCLOUD="$HOME/google-cloud-sdk/bin/gcloud"
if [ -z "$GCLOUD" ] || [ ! -x "$GCLOUD" ]; then
  echo "ERROR: gcloud not found in PATH or $HOME/google-cloud-sdk/bin/gcloud" >&2
  exit 2
fi

# --- account resolution: GSHELL_ACCOUNT, gcloud config, or ~/.gshell_config.json ---
ACCOUNT="${GSHELL_ACCOUNT:-}"
if [ -z "$ACCOUNT" ]; then
  ACCOUNT="$("$GCLOUD" config get-value core/account 2>/dev/null | tail -1 || true)"
fi
if [ -z "$ACCOUNT" ] && [ -f "$HOME/.gshell_config.json" ] && command -v python3 >/dev/null 2>&1; then
  ACCOUNT="$(python3 - "$HOME/.gshell_config.json" 2>/dev/null <<'PY' || true
import json, os, sys
p = os.path.expanduser(sys.argv[1])
try:
    c = json.load(open(p))
    for acc, st in c.get("accounts", {}).items():
        if st == "ACTIVE":
            print(acc); break
except Exception:
    pass
PY
)"
fi
if [ -z "$ACCOUNT" ]; then
  echo "ERROR: no gcloud account found. Run: gcloud auth login" >&2
  exit 2
fi

# --- auto-detect compileSdk from build.gradle(.kts) if not overridden ---
DETECTED_SDK=""
for gf in "$ROOT/app/build.gradle.kts" "$ROOT/app/build.gradle" "$ROOT/build.gradle.kts" "$ROOT/build.gradle"; do
  if [ -f "$gf" ]; then
    DETECTED_SDK="$(grep -E 'compileSdk\s*=?\s*[0-9]+' "$gf" | head -1 | grep -oE '[0-9]+' | head -1 || true)"
    [ -n "$DETECTED_SDK" ] && break
  fi
done
SDK_VER="${DETECTED_SDK:-35}"
ANDROID_PLATFORM="${ANDROID_PLATFORM:-android-${SDK_VER}}"
ANDROID_BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-${SDK_VER}.0.0}"
CMDLINE_URL="${ANDROID_CMDLINE_ZIP:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"

# --- error classification & graceful offline fallback ---
classify_gsh_error() {
  local errlog="$1"
  [ -s "$errlog" ] || return 0
  local msg
  msg="$(cat "$errlog")"
  if printf '%s' "$msg" | grep -qiE 'usage limit|quota|exceeded|50 hours'; then
    echo "OFFLOAD_ERR=QUOTA_EXCEEDED: Cloud Shell free weekly quota may be exhausted." >&2
    echo "FALLBACK: Use offline/local AntiGem (./gradlew assembleDebug), or switch accounts with GSHELL_ACCOUNT=<email>." >&2
    return 12
  elif printf '%s' "$msg" | grep -qiE 'no space left on device|disk full|ENOSPC'; then
    echo "OFFLOAD_ERR=DISK_FULL: Cloud Shell disk/overlay is full." >&2
    echo "FALLBACK: Use offline/local AntiGem, or run 'shell.sh clean-remote' to free Cloud Shell /tmp." >&2
    return 13
  elif printf '%s' "$msg" | grep -qiE 'reauth|auth login|terms of service|permission_denied|unauthorized|token.*expired|invalid_grant'; then
    echo "OFFLOAD_ERR=AUTH_OR_POLICY: Google Cloud auth or updated Terms/Policy acceptance needed." >&2
    echo "FALLBACK: Continue offline in AntiGem now, or re-auth later with 'wizard.sh --auth-gcloud' (or open Cloud Shell in browser once to accept updated terms)." >&2
    return 11
  elif printf '%s' "$msg" | grep -qiE 'timed out|timeout|tunnel stopped|connection closed|connection reset|could not resolve|network is unreachable|temporary failure'; then
    echo "OFFLOAD_ERR=NETWORK: 2G/network drop or Cloud Shell tunnel timeout." >&2
    echo "FALLBACK: Switch to offline/local AntiGem tools instead of wasting tokens retrying, or retry when signal improves ('shell.sh stop' cleans stale tunnels; 'shell.sh fetch-latest' recovers finished builds)." >&2
    return 10
  fi
  return 0
}

# --- gcloud wrapper: forwards stdin; captures stderr to diagnose 2G/quota/auth failures ---
gsh() {
  # $1 = remote shell command (single string)
  # Numeric core.project breaks `gcloud cloud-shell ssh`; pass --project="" if numeric.
  local proj_flag=()
  local cur_proj
  cur_proj="$("$GCLOUD" config get-value core/project 2>/dev/null | tail -1 || true)"
  if [[ "$cur_proj" =~ ^[0-9]+$ ]]; then
    proj_flag=(--project="")
  fi
  local errlog rc=0
  errlog="$(mktemp "${TMPDIR:-/tmp}/gsh_err.XXXXXX")"
  if command -v timeout >/dev/null 2>&1 && [ "${GSH_TIMEOUT:-0}" -gt 0 ] 2>/dev/null; then
    timeout "${GSH_TIMEOUT}" "$GCLOUD" "${proj_flag[@]}" cloud-shell ssh --account="$ACCOUNT" --authorize-session --command="$1" 2>"$errlog" || rc=$?
  else
    "$GCLOUD" "${proj_flag[@]}" cloud-shell ssh --account="$ACCOUNT" --authorize-session --command="$1" 2>"$errlog" || rc=$?
  fi
  [ -s "$errlog" ] && cat "$errlog" >&2
  if [ "$rc" -ne 0 ]; then
    local class_rc=0
    classify_gsh_error "$errlog" || class_rc=$?
    rm -f "$errlog"
    [ "$class_rc" -ne 0 ] && return "$class_rc"
    return "$rc"
  fi
  rm -f "$errlog"
}

remote_env() {
  # Prepended to every remote command
  # ANDROID_USER_HOME + JAVA_TOOL_OPTIONS: $HOME on Cloud Shell is 100% full, so
  # sdkmanager/aapt2/prefs must not write to ~/.android or ~/.java.
  printf 'export ANDROID_HOME=%s ANDROID_SDK_ROOT=%s GRADLE_USER_HOME=%s ANDROID_USER_HOME=/tmp/android-user-home; export JAVA_TOOL_OPTIONS="-Duser.home=/tmp/jhome -Djava.io.tmpdir=/tmp"; export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:/tmp/bin:$PATH"; ' \
    "$REMOTE_SDK" "$REMOTE_SDK" "$REMOTE_GRADLE_HOME"
}

# --- sync: tar+gzip+base64 over stdin ---
sync_up() {
  local with_keystore="${1:-0}"
  local excludes=(--exclude='./.git' --exclude='./.gradle' --exclude='./build' --exclude='./app/build'
                  --exclude='./local.properties' --exclude='./keystore' --exclude='./keystore.properties'
                  --exclude='./.idea' --exclude='*.apk' --exclude='*.aab')
  if [ "$with_keystore" = "1" ]; then
    # only keystore/properties re-included, nothing else
    excludes=(--exclude='./.git' --exclude='./.gradle' --exclude='./build' --exclude='./app/build'
              --exclude='./local.properties' --exclude='./.idea' --exclude='*.apk' --exclude='*.aab')
  fi
  local rcmd
  rcmd="$(remote_env)mkdir -p '$REMOTE_BASE/src' && base64 -d | gunzip | tar -xf - -C '$REMOTE_BASE/src' && echo SYNC_OK"
  echo "▶ [sync] $PROJECT_NAME -> $ACCOUNT:$REMOTE_BASE/src"
  (cd "$ROOT" && tar "${excludes[@]}" -cf - . ) | gzip -1 | base64 | gsh "$rcmd" | grep -q SYNC_OK
  echo "✔ synced"
}

# --- pull a remote file back: base64 over stdout, extracted between markers ---
pull_file() {
  local remote_path="$1" local_dest="$2"
  local rcmd
  rcmd="$(remote_env)f='$remote_path'; if [ -f \"\$f\" ]; then echo @@B64BEGIN@@; base64 -w0 \"\$f\"; echo; echo @@B64END@@; else echo @@NOFILE@@; fi"
  mkdir -p "$LOCAL_OUT"
  local tmp="$LOCAL_OUT/.pull.tmp"
  if ! gsh "$rcmd" > "$tmp"; then
    echo "ERROR: pull failed for $remote_path" >&2
    rm -f "$tmp"; return 1
  fi
  if grep -q '@@NOFILE@@' "$tmp"; then
    echo "ERROR: remote file not found: $remote_path" >&2
    rm -f "$tmp"; return 1
  fi
  mkdir -p "$(dirname "$local_dest")"
  python3 - "$tmp" "$local_dest" <<'PY'
import base64, sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, "r", errors="replace").read()
b = data.split("@@B64BEGIN@@", 1)[1].split("@@B64END@@", 1)[0]
b = "".join(b.split())
open(dst, "wb").write(base64.b64decode(b, validate=False))
print(f"✔ saved {dst} ({len(open(dst,'rb').read())/1048576:.1f} MB)")
PY
  rm -f "$tmp"
}

# ===================== actions =====================

do_probe() {
  echo "account: $ACCOUNT"
  echo "project: $PROJECT_NAME ($ROOT)"
  gsh "$(remote_env)echo REMOTE_OK; hostname; uname -m; nproc; free -m | awk '/Mem:/{print \"mem_mb_avail=\"\$7}'; df -h /tmp | tail -1; echo ---; java -version 2>&1 | head -1; echo ---; [ -d '$REMOTE_SDK/platforms' ] && ls '$REMOTE_SDK/platforms' '$REMOTE_SDK/build-tools' || echo NO_SDK; echo ---; command -v android || echo NO_ANDROID_CLI; echo ---; [ -d '$REMOTE_BASE/src' ] && du -sh '$REMOTE_BASE/src' || echo NO_REMOTE_SRC"
}

do_setup() {
  echo "▶ [setup] installing SDK into $REMOTE_SDK on $ACCOUNT"
  local ANDROID_CLI_URL="${ANDROID_CLI_URL:-https://dl.google.com/android/cli/latest/linux_x86_64/android}"
  local rcmd
  rcmd="$(remote_env)set -e
mkdir -p '$REMOTE_SDK/cmdline-tools' '$REMOTE_GRADLE_HOME' /tmp/android-user-home /tmp/jhome
if [ ! -x '$REMOTE_SDK/cmdline-tools/latest/bin/sdkmanager' ]; then
  echo '[setup] downloading cmdline-tools...'
  tmp=\$(mktemp -d)
  curl -fsSL --retry 3 -o \"\$tmp/tools.zip\" '$CMDLINE_URL'
  unzip -q \"\$tmp/tools.zip\" -d \"\$tmp/x\"
  rm -rf '$REMOTE_SDK/cmdline-tools/latest'
  mv \"\$tmp/x/cmdline-tools\" '$REMOTE_SDK/cmdline-tools/latest'
  rm -rf \"\$tmp\"
fi
yes | '$REMOTE_SDK/cmdline-tools/latest/bin/sdkmanager' --sdk_root='$REMOTE_SDK' --licenses >/dev/null 2>&1 || true
'$REMOTE_SDK/cmdline-tools/latest/bin/sdkmanager' --sdk_root='$REMOTE_SDK' 'platform-tools' 'platforms;$ANDROID_PLATFORM' 'build-tools;$ANDROID_BUILD_TOOLS' | tail -3
if [ ! -x /tmp/bin/android ]; then
  echo '[setup] installing Android CLI (android) into /tmp/bin ...'
  mkdir -p /tmp/bin
  if curl -fsSL --retry 2 -o /tmp/bin/android '$ANDROID_CLI_URL'; then chmod +x /tmp/bin/android; else echo '[setup] android CLI download failed (previews will be unavailable)'; rm -f /tmp/bin/android; fi
fi
# the phone has no rsync; check tar/base64/unzip/gzip present
for t in tar gzip base64 unzip curl; do command -v \$t >/dev/null || echo \"MISSING \$t\"; done
echo SETUP_OK
ls '$REMOTE_SDK/platforms' '$REMOTE_SDK/build-tools'"
  gsh "$rcmd"
  echo "✔ setup done"
}

remote_gradle() {
  # $1 = gradle args, $2 = extra gradle flags
  local args="$1" flags="${2:-}"
  local rcmd
  rcmd="$(remote_env)cd '$REMOTE_BASE/src' && chmod +x gradlew && { ./gradlew $args $flags; echo \$? > /tmp/gradle.rc; } 2>&1 | tee /tmp/last-build.log; exit \$(cat /tmp/gradle.rc)"
  gsh "$rcmd"
}

fetch_build_log() {
  pull_file "/tmp/last-build.log" "$LOCAL_OUT/last-build.log" 2>/dev/null || true
}

do_build_debug() {
  sync_up 0
  echo "▶ [build-debug] assembleDebug on Cloud Shell..."
  if ! remote_gradle "assembleDebug" ""; then
    fetch_build_log
    echo "✖ assembleDebug failed. Log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true
    exit 1
  fi
  fetch_build_log || true
  pull_latest_debug_apk
}

pull_latest_debug_apk() {
  echo "▶ [pull] debug apk"
  local remote_apk="$REMOTE_BASE/src/app/build/outputs/apk/debug/app-debug.apk"
  if ! pull_file "$remote_apk" "$LOCAL_OUT/app-debug.apk" 2>/dev/null; then
    local discovered
    discovered="$(gsh "$(remote_env)find '$REMOTE_BASE/src' -path '*/outputs/apk/*' -name '*-debug.apk' 2>/dev/null | head -1" || true)"
    if [ -n "$discovered" ]; then
      local fname
      fname="$(basename "$discovered")"
      pull_file "$discovered" "$LOCAL_OUT/$fname"
      ls -lh "$LOCAL_OUT/$fname"
      return 0
    fi
    echo "✖ no debug APK found on Cloud Shell." >&2
    return 1
  fi
  ls -lh "$LOCAL_OUT/app-debug.apk"
}

do_fetch_latest() {
  echo "▶ [fetch-latest] recovering build log & debug APK (2G/reconnect mode)..."
  fetch_build_log || true
  [ -f "$LOCAL_OUT/last-build.log" ] && tail -20 "$LOCAL_OUT/last-build.log"
  pull_latest_debug_apk || true
}

do_setup_profile() {
  local prof="${1:-android}"
  case "$prof" in
    android)
      do_setup
      ;;
    ml-llm)
      echo "▶ [setup-profile] installing Python ML/LLM toolset in /tmp/offload-venv..."
      gsh "$(remote_env)python3 -m venv /tmp/offload-venv && /tmp/offload-venv/bin/pip install -q --upgrade pip huggingface_hub datasets transformers && echo PROFILE_ML_OK"
      ;;
    scraping)
      echo "▶ [setup-profile] installing scraping toolset in /tmp/offload-venv..."
      gsh "$(remote_env)python3 -m venv /tmp/offload-venv && /tmp/offload-venv/bin/pip install -q --upgrade pip httpx beautifulsoup4 lxml && echo PROFILE_SCRAPING_OK"
      ;;
    general)
      echo "▶ [setup-profile] checking general CLI & research tools (git, python3, curl, jq, rg, aria2c)..."
      gsh "$(remote_env)for t in git python3 curl jq rg aria2c; do command -v \$t >/dev/null && echo \"[OK] \$t\" || echo \"[MISSING] \$t\"; done"
      ;;
    *)
      echo "Unknown profile: $prof (android|ml-llm|scraping|general)" >&2
      exit 2
      ;;
  esac
}

do_build_release() {
  if [ "${ALLOW_REMOTE_KEYSTORE:-0}" != "1" ]; then
    echo "REFUSED: build-release would upload keystore/ + keystore.properties to Cloud Shell's /tmp (shared VM)." >&2
    echo "Without them the release falls back to DEBUG signing (app/build.gradle.kts)." >&2
    echo "Re-run with ALLOW_REMOTE_KEYSTORE=1 if you accept that; files are shred'd after the build." >&2
    exit 3
  fi
  sync_up 1
  echo "▶ [build-release] assembleRelease on Cloud Shell..."
  local rc=0
  remote_gradle "assembleRelease" "" || rc=$?
  # always scrub secrets before anything else
  gsh "$(remote_env)shred -u '$REMOTE_BASE/src/keystore.properties' 2>/dev/null; rm -rf '$REMOTE_BASE/src/keystore' 2>/dev/null; echo KEYSTORE_SCRUBBED" >/dev/null 2>&1 || true
  if [ "$rc" != "0" ]; then
    fetch_build_log
    echo "✖ assembleRelease failed. Log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true
    exit "$rc"
  fi
  fetch_build_log || true
  echo "▶ [pull] release apk"
  local found=""
  for cand in app-release.apk app-release-unsigned.apk; do
    if pull_file "$REMOTE_BASE/src/app/build/outputs/apk/release/$cand" "$LOCAL_OUT/$cand" 2>/dev/null; then
      found="$cand"
    fi
  done
  # optional AAB
  pull_file "$REMOTE_BASE/src/app/build/outputs/bundle/release/app-release.aab" "$LOCAL_OUT/app-release.aab" 2>/dev/null || true
  if [ -z "$found" ]; then
    echo "✖ no release APK found. Check the Gradle output above." >&2; exit 1
  fi
  ls -lh "$LOCAL_OUT"/*.apk "$LOCAL_OUT"/*.aab 2>/dev/null || true
}

do_preview() {
  local mode="render" fqn="" variant=":app"
  for a in "$@"; do
    case "$a" in
      --list) mode="list" ;;
      --fqn=*) fqn="${a#--fqn=}" ;;
      --variant=*) variant="${a#--variant=}" ;;
      *) echo "unknown preview arg: $a" >&2; exit 2 ;;
    esac
  done
  # preview needs synced project; cheap sync is fine
  sync_up 0
  local rcmd
  if [ "$mode" = "list" ]; then
    rcmd="$(remote_env)cd '$REMOTE_BASE/src' && android preview list '$variant'"
    gsh "$rcmd"
    return
  fi
  if [ -z "$fqn" ]; then
    echo "Usage: shell.sh preview --list | --fqn=<Fqn> [--variant=:app]" >&2; exit 2
  fi
  local outdir="$REMOTE_BASE/previews"
  rcmd="$(remote_env)cd '$REMOTE_BASE/src' && rm -rf '$outdir' && mkdir -p '$outdir' && { android preview render '$variant' --fqn='$fqn' -o '$outdir' --format=json; echo \$? > /tmp/preview.rc; } 2>&1 | tee /tmp/preview.log; exit \$(cat /tmp/preview.rc)"
  gsh "$rcmd"
  # pull every png produced (named after preview id)
  local list
  list="$(gsh "$(remote_env)ls -1 '$outdir' 2>/dev/null")" || true
  if [ -z "$list" ]; then
    echo "no preview PNG produced (see log above). Note: previews must be stateless @Preview composables; Hilt/ViewModel previews fail." >&2
    exit 1
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *.png) pull_file "$outdir/$f" "$LOCAL_OUT/previews/$f" ;; esac
  done <<< "$list"
  ls -1 "$LOCAL_OUT/previews" 2>/dev/null
}

do_custom() {
  if [ "$#" -eq 0 ]; then echo "Usage: shell.sh custom <gradle args...>" >&2; exit 2; fi
  sync_up 0
  echo "▶ [custom] ./gradlew $*"
  if ! remote_gradle "$*" ""; then
    fetch_build_log; echo "✖ gradle failed; log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true; exit 1
  fi
}

do_clean_remote() {
  gsh "$(remote_env)rm -rf '$REMOTE_BASE' '$REMOTE_GRADLE_HOME' '$REMOTE_SDK' /tmp/last-build.log /tmp/preview.log; echo CLEAN_OK"
}

do_accounts() {
  "$GCLOUD" auth list --format="table(account,status)"
}

do_stop() {
  if command -v pkill >/dev/null 2>&1; then
    pkill -f "cloud-shell ssh.*--account=$ACCOUNT" 2>/dev/null || true
    echo "Stopped any local Cloud Shell SSH tunnels for $ACCOUNT (VM will auto-suspend)."
  else
    echo "pkill not found; close any hung gcloud ssh processes manually." >&2
  fi
}

do_find_pull() {
  local pat="${1:?Usage: shell.sh find-pull <filename_or_substring> [local_dir]}"
  local dest="${2:-$LOCAL_OUT}"
  mkdir -p "$dest"
  local matches
  matches="$(gsh "$(remote_env)find ~ /tmp -maxdepth 5 -type f -iname '*${pat}*' ! -path '*/.git/*' ! -path '*/.cache/*' ! -path '*/node_modules/*' ! -path '*/.gradle/*' 2>/dev/null | head -n 20" || true)"
  if [ -z "$matches" ]; then
    echo "No remote files matching '$pat' in ~ or /tmp." >&2
    return 1
  fi
  local count
  count="$(printf '%s\n' "$matches" | wc -l | tr -d ' ')"
  if [ "$count" -eq 1 ]; then
    local rfile fname
    rfile="$matches"
    fname="$(basename "$rfile")"
    echo "▶ [find-pull] 1 match: $rfile"
    pull_file "$rfile" "$dest/$fname"
  else
    echo "Multiple matches ($count) — re-run with a more specific name:"
    printf '%s\n' "$matches"
  fi
}

case "$ACTION" in
  probe) do_probe ;;
  setup) do_setup ;;
  setup-profile) do_setup_profile "${1:-android}" ;;
  accounts) do_accounts ;;
  build-debug) do_build_debug ;;
  build-release) do_build_release ;;
  fetch-latest) do_fetch_latest ;;
  find-pull) do_find_pull "$@" ;;
  preview) do_preview "$@" ;;
  custom) do_custom "$@" ;;
  stop) do_stop ;;
  clean-remote) do_clean_remote ;;
  *) echo "Unknown action: $ACTION (probe|setup|setup-profile|accounts|build-debug|build-release|fetch-latest|find-pull|preview|custom|stop|clean-remote)" >&2; exit 2 ;;
esac
