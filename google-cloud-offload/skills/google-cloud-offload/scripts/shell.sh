#!/usr/bin/env bash
# shell.sh — build an Android project on Google Cloud Shell via gcloud ssh tunnel.
#
# Usage (from project root, or --project <dir>):
#   shell.sh probe
#   shell.sh setup
#   shell.sh setup-profile <android|ml-llm|scraping|general>
#   shell.sh accounts               # list authenticated gcloud accounts
#   shell.sh quota [--json]         # 7-day rolling Cloud Shell usage estimator
#   shell.sh quota-reset [account]  # reset local Cloud Shell usage log (all or one)
#   shell.sh build-debug            # incremental delta-sync when remote tree exists
#   shell.sh build-release          # needs ALLOW_REMOTE_KEYSTORE=1
#   shell.sh save-cache             # snapshot /tmp/gradle-home/caches to Drive (via rclone)
#   shell.sh restore-cache          # restore Gradle caches from Drive to Cloud Shell /tmp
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
#   GSHELL_ACCOUNTS      comma-separated fallback accounts (auto-rotates on quota exit 12)
#   ANDROID_PLATFORM     auto-detected from build.gradle(.kts), fallback android-35
#   ANDROID_BUILD_TOOLS  auto-detected from build.gradle(.kts), fallback 35.0.0
#   ANDROID_CMDLINE_ZIP  commandlinetools zip URL
#   GSH_TIMEOUT          optional ssh timeout in seconds (e.g. 90 on 2G)
#   FORCE_FULL_SYNC=1    skip delta sync and upload full project archive
#   ALLOW_REMOTE_KEYSTORE=1  upload keystore/ + keystore.properties for build-release
set -euo pipefail

ROOT="$PWD"
if [ "${1:-}" = "--project" ]; then
  [ "$#" -ge 2 ] || { echo "ERROR: --project requires a directory" >&2; exit 2; }
  ROOT="$2"; shift 2
fi
[ -d "$ROOT" ] || { echo "ERROR: project directory not found: $ROOT" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd)"
ACTION="${1:-probe}"
shift || true

PROJECT_NAME="$(basename "$ROOT")"
SAFE_NAME="$(printf '%s' "$PROJECT_NAME" | tr -c 'A-Za-z0-9_.-' '_')"
REMOTE_BASE="/tmp/rmt/$SAFE_NAME"
REMOTE_SDK="/tmp/android-sdk"
REMOTE_GRADLE_HOME="/tmp/gradle-home"
LOCAL_OUT="$ROOT/build/remote-outputs"
USAGE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/google-cloud-offload"
USAGE_LOG="${OFFLOAD_USAGE_LOG:-$USAGE_DIR/usage.jsonl}"
WARNED_QUOTA_LOW=0
GCLOUD=""
ACCOUNT=""
ACCOUNT_POOL=()
TRIED_ACCOUNTS=""

# --- local Cloud Shell quota tracking (7-day rolling estimator, ~50h/week free cap) ---
record_usage() {
  local acc="$1" dur_s="$2" rc="$3" ts safe_acc quota_flag=""
  [ -n "$acc" ] || return 0
  mkdir -p "$(dirname "$USAGE_LOG")" 2>/dev/null || return 0
  ts="$(date +%s 2>/dev/null || echo 0)"
  safe_acc="${acc//[\"\\]/}"
  if [ "$rc" -eq 12 ]; then
    quota_flag=',"quota_hit":true'
  fi
  printf '{"ts":%s,"account":"%s","dur_s":%s,"rc":%s%s}\n' \
    "$ts" "$safe_acc" "$dur_s" "$rc" "$quota_flag" >> "$USAGE_LOG" 2>/dev/null || true
}

account_is_quota_blocked() {
  local target="$1"
  [ -n "$target" ] && [ -f "$USAGE_LOG" ] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  python3 - "$USAGE_LOG" "$target" <<'PY'
import json, sys, time
log_p, target = sys.argv[1], sys.argv[2]
cutoff = time.time() - 86400
blocked = False
try:
    with open(log_p, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            try:
                obj = json.loads(s)
            except Exception:
                continue
            if obj.get("account") != target:
                continue
            ts = float(obj.get("ts") or 0)
            if ts >= cutoff and (obj.get("quota_hit") or obj.get("rc") == 12):
                blocked = True
except Exception:
    pass
sys.exit(0 if blocked else 1)
PY
}

check_quota_warning() {
  local target="$1"
  [ "$WARNED_QUOTA_LOW" = "0" ] || return 0
  WARNED_QUOTA_LOW=1
  [ -n "$target" ] && [ -f "$USAGE_LOG" ] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  local warn_msg
  warn_msg="$(python3 - "$USAGE_LOG" "$target" <<'PY' || true
import json, sys, time
log_p, target = sys.argv[1], sys.argv[2]
cutoff = time.time() - 7 * 86400
dur = 0
try:
    with open(log_p, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            try:
                obj = json.loads(s)
            except Exception:
                continue
            if obj.get("account") == target and float(obj.get("ts") or 0) >= cutoff:
                dur += max(0, int(obj.get("dur_s") or 0))
except Exception:
    pass
hrs = dur / 3600.0
if hrs >= 40.0:
    print(f"WARN: Cloud Shell 7-day local estimate for {target} is {hrs:.1f}h / 50h (run 'shell.sh quota' or set GSHELL_ACCOUNTS).")
PY
)"
  [ -n "$warn_msg" ] && echo "$warn_msg" >&2 || true
}

resolve_gcloud() {
  local optional="${1:-0}"
  GCLOUD="${GCLOUD_BIN:-$(command -v gcloud || true)}"
  [ -x "$GCLOUD" ] || GCLOUD="$HOME/google-cloud-sdk/bin/gcloud"
  if [ -z "$GCLOUD" ] || [ ! -x "$GCLOUD" ]; then
    GCLOUD=""
    if [ "$optional" = "1" ]; then
      return 0
    fi
    echo "ERROR: gcloud not found in PATH or $HOME/google-cloud-sdk/bin/gcloud" >&2
    exit 2
  fi
}

_pool_add() {
  local item="$1" existing
  item="$(printf '%s' "$item" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [ -n "$item" ] || return 0
  for existing in ${ACCOUNT_POOL[@]+"${ACCOUNT_POOL[@]}"}; do
    [ "$existing" = "$item" ] && return 0
  done
  ACCOUNT_POOL+=("$item")
}

# --- account resolution: GSHELL_ACCOUNT, GSHELL_ACCOUNTS, gcloud config, or ~/.gshell_config.json ---
resolve_accounts() {
  local optional="${1:-0}" raw item cfg_acc=""
  ACCOUNT_POOL=()
  ACCOUNT=""
  [ -n "${GSHELL_ACCOUNT:-}" ] && _pool_add "$GSHELL_ACCOUNT"
  if [ -n "${GSHELL_ACCOUNTS:-}" ]; then
    raw="${GSHELL_ACCOUNTS}"
    local old_ifs="$IFS"
    IFS=','
    for item in $raw; do
      _pool_add "$item"
    done
    IFS="$old_ifs"
  fi
  if [ "${#ACCOUNT_POOL[@]}" -eq 0 ] && [ -n "$GCLOUD" ]; then
    cfg_acc="$("$GCLOUD" config get-value core/account 2>/dev/null | tail -1 || true)"
    [ -n "$cfg_acc" ] && _pool_add "$cfg_acc"
  fi
  if [ "${#ACCOUNT_POOL[@]}" -eq 0 ] && [ -f "$HOME/.gshell_config.json" ] && command -v python3 >/dev/null 2>&1; then
    cfg_acc="$(python3 - "$HOME/.gshell_config.json" 2>/dev/null <<'PY' || true
import json, os, sys
p = os.path.expanduser(sys.argv[1])
try:
    with open(p, encoding="utf-8") as f:
        c = json.load(f)
    for acc, st in c.get("accounts", {}).items():
        if st == "ACTIVE":
            print(acc)
            break
except Exception:
    pass
PY
)"
    [ -n "$cfg_acc" ] && _pool_add "$cfg_acc"
  fi
  if [ "${#ACCOUNT_POOL[@]}" -eq 0 ]; then
    if [ "$optional" = "1" ]; then
      return 0
    fi
    echo "ERROR: no gcloud account found. Run: gcloud auth login" >&2
    exit 2
  fi
  local cand skipped=""
  for cand in "${ACCOUNT_POOL[@]}"; do
    if account_is_quota_blocked "$cand"; then
      skipped="${skipped:+$skipped,}$cand"
      continue
    fi
    ACCOUNT="$cand"
    if [ -n "$skipped" ] && [ "$optional" = "0" ]; then
      echo "▶ [accounts] skipping quota-limited ($skipped <24h); using $ACCOUNT" >&2
    fi
    return 0
  done
  ACCOUNT="${ACCOUNT_POOL[0]}"
  if [ "$optional" = "0" ]; then
    echo "WARN: all configured accounts hit Cloud Shell quota in the last 24h; trying $ACCOUNT" >&2
  fi
}

mark_account_tried() {
  local acc="$1"
  case ",$TRIED_ACCOUNTS," in
    *",$acc,"*) ;;
    *) TRIED_ACCOUNTS="${TRIED_ACCOUNTS:+$TRIED_ACCOUNTS,}$acc" ;;
  esac
}

account_was_tried() {
  case ",$TRIED_ACCOUNTS," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

rotate_next_account() {
  mark_account_tried "$ACCOUNT"
  local cand
  for cand in ${ACCOUNT_POOL[@]+"${ACCOUNT_POOL[@]}"}; do
    [ -n "$cand" ] || continue
    account_was_tried "$cand" && continue
    account_is_quota_blocked "$cand" && continue
    echo "▶ [accounts] quota exceeded on $ACCOUNT -> rotating to $cand" >&2
    ACCOUNT="$cand"
    return 0
  done
  return 1
}

run_with_rotation() {
  local fn="$1" rc=0
  shift
  while true; do
    rc=0
    "$fn" "$@" || rc=$?
    if [ "$rc" -eq 12 ] && rotate_next_account; then
      echo "▶ [accounts] retrying $fn with $ACCOUNT..." >&2
      continue
    fi
    return "$rc"
  done
}

# --- auto-detect compileSdk from build.gradle(.kts) if not overridden ---
DETECTED_SDK=""
for gf in "$ROOT/app/build.gradle.kts" "$ROOT/app/build.gradle" "$ROOT/build.gradle.kts" "$ROOT/build.gradle"; do
  if [ -f "$gf" ]; then
    DETECTED_SDK="$(grep -E 'compileSdk(Version)?[[:space:]]*=?[[:space:]]*[0-9]+' "$gf" | head -1 | grep -oE '[0-9]+' | head -1 || true)"
    [ -n "$DETECTED_SDK" ] && break
  fi
done
SDK_VER="${DETECTED_SDK:-35}"
ANDROID_PLATFORM="${ANDROID_PLATFORM:-android-${SDK_VER}}"
ANDROID_BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-${SDK_VER}.0.0}"
CMDLINE_URL="${ANDROID_CMDLINE_ZIP:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"

# --- error classification & graceful offline fallback ---
classify_gsh_error() {
  local errlog="$1" raw_rc="${2:-1}"
  if [ "$raw_rc" -eq 124 ]; then
    echo "OFFLOAD_ERR=NETWORK: Cloud Shell SSH timed out after ${GSH_TIMEOUT:-0}s on slow network." >&2
    echo "FALLBACK: Switch to offline/local AntiGem tools instead of wasting tokens retrying, or retry when signal improves ('shell.sh stop' cleans stale tunnels; 'shell.sh fetch-latest' recovers finished builds)." >&2
    return 10
  fi
  [ -s "$errlog" ] || return 0
  if grep -qiE 'usage limit|quota|exceeded|50 hours' "$errlog"; then
    echo "OFFLOAD_ERR=QUOTA_EXCEEDED: Cloud Shell free weekly quota may be exhausted." >&2
    echo "FALLBACK: Use offline/local AntiGem (./gradlew assembleDebug), or switch accounts with GSHELL_ACCOUNT=<email>." >&2
    return 12
  elif grep -qiE 'no space left on device|disk full|ENOSPC' "$errlog"; then
    echo "OFFLOAD_ERR=DISK_FULL: Cloud Shell disk/overlay is full." >&2
    echo "FALLBACK: Use offline/local AntiGem, or run 'shell.sh clean-remote' to free Cloud Shell /tmp." >&2
    return 13
  elif grep -qiE 'reauth|auth login|terms of service|permission_denied|unauthorized|token.*expired|invalid_grant' "$errlog"; then
    echo "OFFLOAD_ERR=AUTH_OR_POLICY: Google Cloud auth or updated Terms/Policy acceptance needed." >&2
    echo "FALLBACK: Continue offline in AntiGem now, or re-auth later with 'wizard.sh --auth-gcloud' (or open Cloud Shell in browser once to accept updated terms)." >&2
    return 11
  elif grep -qiE 'timed out|timeout|tunnel stopped|connection closed|connection reset|could not resolve|network is unreachable|temporary failure' "$errlog"; then
    echo "OFFLOAD_ERR=NETWORK: 2G/network drop or Cloud Shell tunnel timeout." >&2
    echo "FALLBACK: Switch to offline/local AntiGem tools instead of wasting tokens retrying, or retry when signal improves ('shell.sh stop' cleans stale tunnels; 'shell.sh fetch-latest' recovers finished builds)." >&2
    return 10
  fi
  return 0
}

# --- gcloud wrapper: forwards stdin; captures stderr to diagnose 2G/quota/auth failures ---
gsh() {
  local proj_flag=() cur_proj
  cur_proj="$("$GCLOUD" config get-value core/project 2>/dev/null | tail -1 || true)"
  if [[ "$cur_proj" =~ ^[0-9]+$ ]]; then
    proj_flag=(--project="")
  fi
  local errlog rc=0 start_ts end_ts dur_s final_rc
  errlog="$(mktemp "${TMPDIR:-/tmp}/gsh_err.XXXXXX")"
  start_ts="$(date +%s 2>/dev/null || echo 0)"
  if command -v timeout >/dev/null 2>&1 && [ "${GSH_TIMEOUT:-0}" -gt 0 ] 2>/dev/null; then
    timeout "${GSH_TIMEOUT}" "$GCLOUD" ${proj_flag[@]+"${proj_flag[@]}"} cloud-shell ssh --account="$ACCOUNT" --authorize-session --command="$1" 2>"$errlog" || rc=$?
  else
    "$GCLOUD" ${proj_flag[@]+"${proj_flag[@]}"} cloud-shell ssh --account="$ACCOUNT" --authorize-session --command="$1" 2>"$errlog" || rc=$?
  fi
  end_ts="$(date +%s 2>/dev/null || echo 0)"
  dur_s=$((end_ts - start_ts))
  [ "$dur_s" -lt 0 ] && dur_s=0
  [ -s "$errlog" ] && cat "$errlog" >&2
  final_rc="$rc"
  if [ "$rc" -ne 0 ]; then
    local class_rc=0
    classify_gsh_error "$errlog" "$rc" || class_rc=$?
    [ "$class_rc" -ne 0 ] && final_rc="$class_rc"
  fi
  rm -f "$errlog"
  record_usage "$ACCOUNT" "$dur_s" "$final_rc"
  check_quota_warning "$ACCOUNT"
  return "$final_rc"
}

remote_env() {
  # ANDROID_USER_HOME + JAVA_TOOL_OPTIONS keep sdkmanager/aapt2 off Cloud Shell's small $HOME.
  printf 'export ANDROID_HOME=%s ANDROID_SDK_ROOT=%s GRADLE_USER_HOME=%s ANDROID_USER_HOME=/tmp/android-user-home; export JAVA_TOOL_OPTIONS="-Duser.home=/tmp/jhome -Djava.io.tmpdir=/tmp"; export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:/tmp/bin:$PATH"; ' \
    "$REMOTE_SDK" "$REMOTE_SDK" "$REMOTE_GRADLE_HOME"
}

# --- sync: delta-tar when remote tree exists, full tar+gzip+base64 fallback ---
sync_up() {
  local with_keystore="${1:-0}"
  local excludes=(--exclude='./.git' --exclude='./.gradle' --exclude='./build' --exclude='./app/build'
                  --exclude='./local.properties' --exclude='./keystore' --exclude='./keystore.properties'
                  --exclude='./.idea' --exclude='*.apk' --exclude='*.aab')
  if [ "$with_keystore" = "1" ]; then
    excludes=(--exclude='./.git' --exclude='./.gradle' --exclude='./build' --exclude='./app/build'
              --exclude='./local.properties' --exclude='./.idea' --exclude='*.apk' --exclude='*.aab')
  fi
  mkdir -p "$LOCAL_OUT"
  local safe_acc manifest new_manifest delta_list del_list
  safe_acc="$(printf '%s' "$ACCOUNT" | tr -c 'A-Za-z0-9_.-' '_')"
  manifest="$LOCAL_OUT/.sync-manifest.${safe_acc}.json"
  new_manifest="$LOCAL_OUT/.sync-manifest.${safe_acc}.new.json"
  delta_list="$LOCAL_OUT/.sync-delta.txt"
  del_list="$LOCAL_OUT/.sync-delete.txt"

  if [ "${FORCE_FULL_SYNC:-0}" != "1" ] && [ "$with_keystore" = "0" ] && [ -f "$manifest" ] && command -v python3 >/dev/null 2>&1; then
    python3 - "$ROOT" "$manifest" "$new_manifest" "$delta_list" "$del_list" <<'PY'
import hashlib, json, os, sys
root, old_p, new_p, chg_p, del_p = sys.argv[1:]
skip_dirs = {".git", ".gradle", "build", ".idea"}
skip_paths = {"local.properties", "keystore.properties", "keystore"}
with open(old_p, encoding="utf-8") as f:
    old = json.load(f) if os.path.exists(old_p) else {}
cur = {}
for dp, dn, fn in os.walk(root):
    dn[:] = [d for d in dn if d not in skip_dirs and os.path.relpath(os.path.join(dp, d), root) != "app/build"]
    for f in fn:
        if f.endswith((".apk", ".aab")):
            continue
        full = os.path.join(dp, f)
        if not os.path.isfile(full):
            continue
        rel = os.path.relpath(full, root).replace(os.sep, "/")
        if rel in skip_paths or rel.startswith("keystore/"):
            continue
        with open(full, "rb") as fh:
            cur[rel] = hashlib.sha256(fh.read()).hexdigest()
changed = [k for k, v in cur.items() if old.get(k) != v]
deleted = [k for k in old.keys() if k not in cur]
with open(new_p, "w", encoding="utf-8") as f:
    json.dump(cur, f)
with open(chg_p, "w", encoding="utf-8") as f:
    f.write(("\n".join(changed) + "\n") if changed else "")
with open(del_p, "w", encoding="utf-8") as f:
    f.write(("\n".join(deleted) + "\n") if deleted else "")
PY
    local n_chg n_del
    n_chg="$(wc -l < "$delta_list" | tr -d ' ')"
    n_del="$(wc -l < "$del_list" | tr -d ' ')"

    if [ "$n_chg" -eq 0 ] && [ "$n_del" -eq 0 ]; then
      local chk_out chk_rc=0
      chk_out="$(gsh "test -f '$REMOTE_BASE/.synced' && echo REMOTE_SYNCED || echo NEED_FULL_SYNC")" || chk_rc=$?
      [ "$chk_rc" -ne 0 ] && { rm -f "$new_manifest" "$delta_list" "$del_list"; return "$chk_rc"; }
      if printf '%s\n' "$chk_out" | grep -q REMOTE_SYNCED; then
        mv "$new_manifest" "$manifest"
        rm -f "$delta_list" "$del_list"
        echo "▶ [sync] delta: 0 changed files (skipped upload)"
        return 0
      fi
    elif [ "$n_chg" -le 120 ] && [ "$n_del" -le 120 ]; then
      local del_cmd=""
      if [ "$n_del" -gt 0 ]; then
        del_cmd="$(python3 -c 'import shlex,sys; print("rm -f " + " ".join(shlex.quote(l.strip()) for l in open(sys.argv[1]) if l.strip()))' "$del_list") && "
      fi
      local rcmd sync_out sync_rc=0
      if [ "$n_chg" -eq 0 ]; then
        rcmd="$(remote_env)test -f '$REMOTE_BASE/.synced' || { echo NEED_FULL_SYNC; exit 0; }; cd '$REMOTE_BASE/src' && ${del_cmd}echo SYNC_OK"
        echo "▶ [sync] delta: removing $n_del deleted file(s) -> $ACCOUNT:$REMOTE_BASE/src"
        sync_out="$(gsh "$rcmd")" || sync_rc=$?
      else
        rcmd="$(remote_env)test -f '$REMOTE_BASE/.synced' || { echo NEED_FULL_SYNC; exit 0; }; mkdir -p '$REMOTE_BASE/src' && cd '$REMOTE_BASE/src' && ${del_cmd}base64 -d | gunzip | tar -xf - -C '$REMOTE_BASE/src' && echo SYNC_OK"
        echo "▶ [sync] delta: $n_chg changed, $n_del deleted -> $ACCOUNT:$REMOTE_BASE/src"
        sync_out="$(tar -C "$ROOT" --verbatim-files-from -T "$delta_list" -cf - | gzip -1 | base64 | gsh "$rcmd")" || sync_rc=$?
      fi
      if [ "$sync_rc" -ne 0 ]; then
        rm -f "$new_manifest" "$delta_list" "$del_list"
        return "$sync_rc"
      fi
      if printf '%s\n' "$sync_out" | grep -q SYNC_OK; then
        mv "$new_manifest" "$manifest"
        rm -f "$delta_list" "$del_list"
        echo "✔ delta synced ($n_chg changed, $n_del deleted)"
        return 0
      fi
    fi
    rm -f "$new_manifest" "$delta_list" "$del_list"
  fi

  local rcmd sync_out sync_rc=0
  rcmd="$(remote_env)mkdir -p '$REMOTE_BASE/src' && base64 -d | gunzip | tar -xf - -C '$REMOTE_BASE/src' && touch '$REMOTE_BASE/.synced' && echo SYNC_OK"
  echo "▶ [sync] full: $PROJECT_NAME -> $ACCOUNT:$REMOTE_BASE/src"
  sync_out="$(tar -C "$ROOT" "${excludes[@]}" -cf - . | gzip -1 | base64 | gsh "$rcmd")" || sync_rc=$?
  [ "$sync_rc" -ne 0 ] && return "$sync_rc"
  if ! printf '%s\n' "$sync_out" | grep -q SYNC_OK; then
    echo "ERROR: remote sync did not report SYNC_OK." >&2
    return 1
  fi
  if [ "$with_keystore" = "0" ] && command -v python3 >/dev/null 2>&1; then
    python3 - "$ROOT" "$manifest" <<'PY'
import hashlib, json, os, sys
root, out_p = sys.argv[1], sys.argv[2]
skip_dirs = {".git", ".gradle", "build", ".idea"}
skip_paths = {"local.properties", "keystore.properties", "keystore"}
cur = {}
for dp, dn, fn in os.walk(root):
    dn[:] = [d for d in dn if d not in skip_dirs and os.path.relpath(os.path.join(dp, d), root) != "app/build"]
    for f in fn:
        if f.endswith((".apk", ".aab")): continue
        full = os.path.join(dp, f)
        if not os.path.isfile(full): continue
        rel = os.path.relpath(full, root).replace(os.sep, "/")
        if rel in skip_paths or rel.startswith("keystore/"): continue
        with open(full, "rb") as fh:
            cur[rel] = hashlib.sha256(fh.read()).hexdigest()
with open(out_p, "w", encoding="utf-8") as f:
    json.dump(cur, f)
PY
  fi
  echo "✔ synced"
}

# --- pull a remote file back: base64 over stdout, extracted between markers ---
pull_file() {
  local remote_path="$1" local_dest="$2"
  local rp_q
  rp_q="$(printf '%q' "$remote_path")"
  local rcmd
  rcmd="$(remote_env)f=$rp_q; if [ -f \"\$f\" ]; then echo @@B64BEGIN@@; base64 -w0 \"\$f\"; echo; echo @@B64END@@; else echo @@NOFILE@@; fi"
  mkdir -p "$LOCAL_OUT"
  local tmp="$LOCAL_OUT/.pull.tmp" rc=0
  gsh "$rcmd" > "$tmp" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "ERROR: pull failed for $remote_path" >&2
    rm -f "$tmp"; return "$rc"
  fi
  if grep -q '@@NOFILE@@' "$tmp"; then
    echo "ERROR: remote file not found: $remote_path" >&2
    rm -f "$tmp"; return 1
  fi
  mkdir -p "$(dirname "$local_dest")"
  python3 - "$tmp" "$local_dest" <<'PY'
import base64, os, sys
src, dst = sys.argv[1], sys.argv[2]
with open(src, "r", errors="replace", encoding="utf-8") as f:
    data = f.read()
b = data.split("@@B64BEGIN@@", 1)[1].split("@@B64END@@", 1)[0]
b = "".join(b.split())
with open(dst, "wb") as f:
    f.write(base64.b64decode(b, validate=False))
print(f"✔ saved {dst} ({os.path.getsize(dst)/1048576:.1f} MB)")
PY
  rm -f "$tmp"
}

# ===================== actions =====================

do_probe() {
  echo "account: $ACCOUNT"
  echo "project: $PROJECT_NAME ($ROOT)"
  gsh "$(remote_env)echo REMOTE_OK; hostname; uname -m; nproc; free -m | awk '/Mem:/{print \"mem_mb_avail=\"\$7}'; df -h /tmp | tail -1; echo ---; java -version 2>&1 | grep -v 'Picked up' | head -1 || true; echo ---; [ -d '$REMOTE_SDK/platforms' ] && ls '$REMOTE_SDK/platforms' '$REMOTE_SDK/build-tools' || echo NO_SDK; echo ---; command -v android || echo NO_ANDROID_CLI; echo ---; [ -d '$REMOTE_BASE/src' ] && du -sh '$REMOTE_BASE/src' || echo NO_REMOTE_SRC"
}

do_setup() {
  echo "▶ [setup] installing SDK into $REMOTE_SDK on $ACCOUNT"
  local ANDROID_CLI_URL="${ANDROID_CLI_URL:-https://dl.google.com/android/cli/latest/linux_x86_64/android}"
  local rcmd
  rcmd="$(remote_env)set -eo pipefail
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
for t in tar gzip base64 unzip curl; do command -v \$t >/dev/null || echo \"MISSING \$t\"; done
echo SETUP_OK
ls '$REMOTE_SDK/platforms' '$REMOTE_SDK/build-tools'"
  gsh "$rcmd" || return $?
  echo "✔ setup done"
}

do_setup_profile() {
  local prof="${1:-android}"
  case "$prof" in
    android) do_setup ;;
    ml-llm)
      echo "▶ [setup-profile] installing Python ML/LLM toolset in /tmp/offload-venv..."
      gsh "$(remote_env)python3 -m venv /tmp/offload-venv && /tmp/offload-venv/bin/pip install -q --upgrade pip huggingface_hub datasets transformers && echo PROFILE_ML_OK" || return $?
      ;;
    scraping)
      echo "▶ [setup-profile] installing scraping toolset in /tmp/offload-venv..."
      gsh "$(remote_env)python3 -m venv /tmp/offload-venv && /tmp/offload-venv/bin/pip install -q --upgrade pip httpx beautifulsoup4 lxml && echo PROFILE_SCRAPING_OK" || return $?
      ;;
    general)
      echo "▶ [setup-profile] checking general CLI & research tools (git, python3, curl, jq, rg, aria2c)..."
      gsh "$(remote_env)for t in git python3 curl jq rg aria2c; do command -v \$t >/dev/null && echo \"[OK] \$t\" || echo \"[MISSING] \$t\"; done" || return $?
      ;;
    *)
      echo "Unknown profile: $prof (android|ml-llm|scraping|general)" >&2
      exit 2
      ;;
  esac
}

remote_gradle() {
  local args="$1" flags="${2:-}"
  local rcmd
  rcmd="$(remote_env)rm -f /tmp/gradle.rc && cd '$REMOTE_BASE/src' && chmod +x gradlew && { ./gradlew $args $flags; echo \$? > /tmp/gradle.rc; } 2>&1 | tee /tmp/last-build.log; exit \$(cat /tmp/gradle.rc 2>/dev/null || echo 1)"
  gsh "$rcmd"
}

fetch_build_log() {
  pull_file "/tmp/last-build.log" "$LOCAL_OUT/last-build.log" 2>/dev/null || true
}

do_build_debug() {
  sync_up 0 || return $?
  echo "▶ [build-debug] assembleDebug on Cloud Shell ($ACCOUNT)..."
  local rc=0
  remote_gradle "assembleDebug" "" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -lt 10 ] || [ "$rc" -gt 13 ]; then
      fetch_build_log
      echo "✖ assembleDebug failed. Log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true
    fi
    return "$rc"
  fi
  fetch_build_log || true
  pull_latest_debug_apk || return $?
}

pull_latest_debug_apk() {
  echo "▶ [pull] debug apk"
  local remote_apk="$REMOTE_BASE/src/app/build/outputs/apk/debug/app-debug.apk"
  local p_rc=0
  pull_file "$remote_apk" "$LOCAL_OUT/app-debug.apk" 2>/dev/null || p_rc=$?
  if [ "$p_rc" -ne 0 ]; then
    [ "$p_rc" -ge 10 ] && [ "$p_rc" -le 13 ] && return "$p_rc"
    local discovered="" d_rc=0
    discovered="$(gsh "$(remote_env)find '$REMOTE_BASE/src' -path '*/outputs/apk/*' -name '*-debug.apk' 2>/dev/null | head -1")" || d_rc=$?
    [ "$d_rc" -ne 0 ] && return "$d_rc"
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

do_build_release() {
  if [ "${ALLOW_REMOTE_KEYSTORE:-0}" != "1" ]; then
    echo "REFUSED: build-release would upload keystore/ + keystore.properties to Cloud Shell's /tmp (shared VM)." >&2
    echo "Without them the release falls back to DEBUG signing (app/build.gradle.kts)." >&2
    echo "Re-run with ALLOW_REMOTE_KEYSTORE=1 if you accept that; files are shred'd after the build." >&2
    return 3
  fi
  sync_up 1 || return $?
  echo "▶ [build-release] assembleRelease on Cloud Shell ($ACCOUNT)..."
  local rc=0
  remote_gradle "assembleRelease" "" || rc=$?
  if [ "$rc" -ge 10 ] && [ "$rc" -le 13 ]; then
    echo "WARN: remote connection/auth failed; remember to clean any uploaded keystore later with 'shell.sh clean-remote'." >&2
    return "$rc"
  fi
  gsh "$(remote_env)shred -u '$REMOTE_BASE/src/keystore.properties' 2>/dev/null; rm -rf '$REMOTE_BASE/src/keystore' 2>/dev/null; echo KEYSTORE_SCRUBBED" >/dev/null 2>&1 || true
  if [ "$rc" != "0" ]; then
    fetch_build_log
    echo "✖ assembleRelease failed. Log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true
    return "$rc"
  fi
  fetch_build_log || true
  echo "▶ [pull] release apk"
  local found=""
  for cand in app-release.apk app-release-unsigned.apk; do
    if pull_file "$REMOTE_BASE/src/app/build/outputs/apk/release/$cand" "$LOCAL_OUT/$cand" 2>/dev/null; then
      found="$cand"
    fi
  done
  pull_file "$REMOTE_BASE/src/app/build/outputs/bundle/release/app-release.aab" "$LOCAL_OUT/app-release.aab" 2>/dev/null || true
  if [ -z "$found" ]; then
    echo "✖ no release APK found. Check the Gradle output above." >&2; return 1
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
      *) echo "unknown preview arg: $a" >&2; return 2 ;;
    esac
  done
  if [ "$mode" = "render" ] && [ -z "$fqn" ]; then
    echo "Usage: shell.sh preview --list | --fqn=<Fqn> [--variant=:app]" >&2; return 2
  fi
  sync_up 0 || return $?
  local rcmd
  if [ "$mode" = "list" ]; then
    rcmd="$(remote_env)cd '$REMOTE_BASE/src' && android preview list '$variant'"
    gsh "$rcmd" || return $?
    return 0
  fi
  local outdir="$REMOTE_BASE/previews"
  rcmd="$(remote_env)rm -f /tmp/preview.rc && cd '$REMOTE_BASE/src' && rm -rf '$outdir' && mkdir -p '$outdir' && { android preview render '$variant' --fqn='$fqn' -o '$outdir' --format=json; echo \$? > /tmp/preview.rc; } 2>&1 | tee /tmp/preview.log; exit \$(cat /tmp/preview.rc 2>/dev/null || echo 1)"
  gsh "$rcmd" || return $?
  local list="" l_rc=0
  list="$(gsh "$(remote_env)ls -1 '$outdir' 2>/dev/null")" || l_rc=$?
  [ "$l_rc" -ne 0 ] && return "$l_rc"
  if [ -z "$list" ]; then
    echo "no preview PNG produced (see log above). Note: previews must be stateless @Preview composables; Hilt/ViewModel previews fail." >&2
    return 1
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *.png) pull_file "$outdir/$f" "$LOCAL_OUT/previews/$f" || return $? ;; esac
  done <<< "$list"
  ls -1 "$LOCAL_OUT/previews" 2>/dev/null
}

do_custom() {
  if [ "$#" -eq 0 ]; then echo "Usage: shell.sh custom <gradle args...>" >&2; return 2; fi
  sync_up 0 || return $?
  echo "▶ [custom] ./gradlew $* ($ACCOUNT)"
  local rc=0
  remote_gradle "$*" "" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -lt 10 ] || [ "$rc" -gt 13 ]; then
      fetch_build_log
      echo "✖ gradle failed; log tail:" >&2; tail -40 "$LOCAL_OUT/last-build.log" >&2 || true
    fi
    return "$rc"
  fi
}

do_clean_remote() {
  gsh "$(remote_env)rm -rf '$REMOTE_BASE' '$REMOTE_GRADLE_HOME' '$REMOTE_SDK' /tmp/last-build.log /tmp/preview.log; echo CLEAN_OK"
  rm -f "$LOCAL_OUT"/.sync-manifest*.json
}

do_save_cache() {
  command -v rclone >/dev/null 2>&1 || { echo "ERROR: rclone required for save-cache." >&2; exit 2; }
  local remote="${GDRIVE_REMOTE:-gdrive}"
  mkdir -p "$LOCAL_OUT"
  local tmp_arc="$LOCAL_OUT/gradle-cache.tar.gz"
  echo "▶ [save-cache] packing $REMOTE_GRADLE_HOME/caches on Cloud Shell..."
  local out rc=0
  out="$(gsh "$(remote_env)[ -d '$REMOTE_GRADLE_HOME/caches' ] && tar -czf /tmp/gradle-cache.tar.gz -C '$REMOTE_GRADLE_HOME' caches && echo CACHE_PACKED")" || rc=$?
  [ "$rc" -ne 0 ] && return "$rc"
  if ! printf '%s\n' "$out" | grep -q CACHE_PACKED; then
    echo "ERROR: $REMOTE_GRADLE_HOME/caches not found on Cloud Shell (run a build first)." >&2
    return 1
  fi
  pull_file "/tmp/gradle-cache.tar.gz" "$tmp_arc"
  rclone copy "$tmp_arc" "${remote}:antigem-offload/caches/" --progress
  rm -f "$tmp_arc"
  echo "✔ Gradle cache saved to ${remote}:antigem-offload/caches/gradle-cache.tar.gz"
}

do_restore_cache() {
  command -v rclone >/dev/null 2>&1 || { echo "ERROR: rclone required for restore-cache." >&2; exit 2; }
  local remote="${GDRIVE_REMOTE:-gdrive}"
  mkdir -p "$LOCAL_OUT"
  local tmp_arc="$LOCAL_OUT/gradle-cache.tar.gz"
  echo "▶ [restore-cache] downloading gradle-cache.tar.gz from ${remote}:..."
  rclone copy "${remote}:antigem-offload/caches/gradle-cache.tar.gz" "$LOCAL_OUT" --progress
  [ -f "$tmp_arc" ] || { echo "ERROR: gradle-cache.tar.gz not found in Drive." >&2; exit 1; }
  echo "▶ [restore-cache] uploading to Cloud Shell $REMOTE_GRADLE_HOME..."
  local out rc=0
  out="$(base64 "$tmp_arc" | gsh "$(remote_env)mkdir -p '$REMOTE_GRADLE_HOME' && base64 -d | tar -xzf - -C '$REMOTE_GRADLE_HOME' && echo CACHE_RESTORED")" || rc=$?
  [ "$rc" -ne 0 ] && { rm -f "$tmp_arc"; return "$rc"; }
  if ! printf '%s\n' "$out" | grep -q CACHE_RESTORED; then
    rm -f "$tmp_arc"
    echo "ERROR: failed to unpack Gradle cache on Cloud Shell." >&2
    return 1
  fi
  rm -f "$tmp_arc"
  echo "✔ Gradle cache restored on Cloud Shell"
}

do_accounts() {
  "$GCLOUD" auth list --format="table(account,status)"
}

do_stop() {
  if command -v pkill >/dev/null 2>&1; then
    local acc stopped=0
    for acc in ${ACCOUNT_POOL[@]+"${ACCOUNT_POOL[@]}"}; do
      pkill -f "cloud-shell ssh.*--account=$acc" 2>/dev/null || true
      stopped=$((stopped + 1))
    done
    [ "$stopped" -eq 0 ] && pkill -f "cloud-shell ssh.*--account=$ACCOUNT" 2>/dev/null || true
    echo "Stopped any local Cloud Shell SSH tunnels for pool (${ACCOUNT_POOL[*]:-$ACCOUNT}) (VM will auto-suspend)."
  else
    echo "pkill not found; close any hung gcloud ssh processes manually." >&2
  fi
}

do_quota() {
  local json_mode=0 a pool_csv=""
  for a in "$@"; do
    case "$a" in
      --json) json_mode=1 ;;
      *) echo "Usage: shell.sh quota [--json]" >&2; exit 2 ;;
    esac
  done
  command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 required for quota estimator." >&2; exit 2; }
  if [ "${#ACCOUNT_POOL[@]}" -gt 0 ]; then
    local old_ifs="$IFS"
    IFS=','
    pool_csv="${ACCOUNT_POOL[*]}"
    IFS="$old_ifs"
  fi
  python3 - "$USAGE_LOG" "$json_mode" "$ACCOUNT" "$pool_csv" <<'PY'
import json, os, sys, time

log_p, json_mode, active_acc, pool_csv = sys.argv[1], sys.argv[2] == "1", sys.argv[3], sys.argv[4]
pool = [x for x in pool_csv.split(",") if x]
now = time.time()
win_7d = now - 7 * 86400
win_24h = now - 86400

by_acc = {}
if os.path.isfile(log_p):
    with open(log_p, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            try:
                obj = json.loads(s)
            except Exception:
                continue
            acc = obj.get("account") or "unknown"
            ts = float(obj.get("ts") or 0)
            if ts < win_7d:
                continue
            st = by_acc.setdefault(acc, {"dur_s": 0, "sessions": 0, "quota_hit_24h": False, "last_hit": None})
            st["dur_s"] += max(0, int(obj.get("dur_s") or 0))
            st["sessions"] += 1
            if ts >= win_24h and (obj.get("quota_hit") or obj.get("rc") == 12):
                st["quota_hit_24h"] = True
                st["last_hit"] = int(ts) if st["last_hit"] is None else max(st["last_hit"], int(ts))

for p in pool:
    by_acc.setdefault(p, {"dur_s": 0, "sessions": 0, "quota_hit_24h": False, "last_hit": None})

rows = []
total_s = 0
total_sessions = 0
for acc, st in sorted(by_acc.items(), key=lambda kv: (kv[0] not in pool, kv[0])):
    hrs = round(st["dur_s"] / 3600.0, 2)
    rem = round(max(0.0, 50.0 - hrs), 2)
    pct = round((hrs / 50.0) * 100.0, 1)
    status = "QUOTA_HIT_24H" if st["quota_hit_24h"] else ("APPROACHING_50H_CAP" if hrs >= 40.0 else "OK")
    rows.append({
        "account": acc,
        "hours_7d": hrs,
        "sessions_7d": st["sessions"],
        "remaining_hours_est": rem,
        "pct_used": pct,
        "quota_hit_24h": st["quota_hit_24h"],
        "last_quota_hit_ts": st["last_hit"],
        "status": status,
    })
    total_s += st["dur_s"]
    total_sessions += st["sessions"]

report = {
    "usage_log": log_p,
    "window_days": 7,
    "weekly_limit_hours": 50.0,
    "warn_threshold_hours": 40.0,
    "active_account": active_acc or None,
    "pool": pool,
    "total_hours_7d": round(total_s / 3600.0, 2),
    "total_sessions_7d": total_sessions,
    "accounts": rows,
}

if json_mode:
    print(json.dumps(report, indent=2))
else:
    print("Cloud Shell local quota estimate (7-day rolling window, ~50h/wk free cap per account)")
    print(f"Usage log: {log_p}")
    if active_acc:
        print(f"Active/selected account: {active_acc}")
    if len(pool) > 1:
        print("Account pool: " + ", ".join(pool))
    if not rows:
        print("No Cloud Shell sessions logged in the last 7 days (0.00h / 50h).")
    else:
        for r in rows:
            print(f"  - {r['account']}: {r['hours_7d']:.2f}h / 50h ({r['pct_used']:.1f}%, ~{r['remaining_hours_est']:.2f}h left, {r['sessions_7d']} sessions) [{r['status']}]")
        print(f"Total across accounts (7d): {report['total_hours_7d']:.2f}h across {total_sessions} sessions")
PY
}

do_quota_reset() {
  local target="${1:-}"
  if [ ! -f "$USAGE_LOG" ]; then
    echo "No usage log found at $USAGE_LOG (nothing to reset)."
    return 0
  fi
  if [ -z "$target" ]; then
    rm -f "$USAGE_LOG"
    echo "✔ Cleared Cloud Shell local usage log ($USAGE_LOG)"
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$USAGE_LOG" "$target" <<'PY'
import json, sys
log_p, target = sys.argv[1], sys.argv[2]
kept, removed = [], 0
with open(log_p, "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        s = line.strip()
        if not s:
            continue
        try:
            obj = json.loads(s)
        except Exception:
            kept.append(s)
            continue
        if obj.get("account") == target:
            removed += 1
        else:
            kept.append(s)
with open(log_p, "w", encoding="utf-8") as f:
    for line in kept:
        f.write(line + "\n")
print(f"✔ Removed {removed} usage entry(s) for {target} from {log_p}")
PY
  else
    rm -f "$USAGE_LOG"
    echo "✔ Cleared Cloud Shell local usage log ($USAGE_LOG)"
  fi
}

do_find_pull() {
  local pat="${1:?Usage: shell.sh find-pull <filename_or_substring> [local_dir]}"
  case "$pat" in
    *\'*|*\"*|*\;*|*\$*) echo "ERROR: invalid characters in search pattern." >&2; exit 2 ;;
  esac
  local dest="${2:-$LOCAL_OUT}"
  mkdir -p "$dest"
  local matches="" m_rc=0
  matches="$(gsh "$(remote_env)find ~ /tmp -maxdepth 5 -type f -iname '*${pat}*' ! -path '*/.git/*' ! -path '*/.cache/*' ! -path '*/node_modules/*' ! -path '*/.gradle/*' 2>/dev/null | head -n 20")" || m_rc=$?
  [ "$m_rc" -ne 0 ] && return "$m_rc"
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
  quota)
    resolve_gcloud 1
    resolve_accounts 1
    do_quota "$@"
    ;;
  quota-reset)
    do_quota_reset "$@"
    ;;
  probe|setup|setup-profile|build-debug|build-release|restore-cache|preview|custom)
    resolve_gcloud 0
    resolve_accounts 0
    case "$ACTION" in
      probe) run_with_rotation do_probe ;;
      setup) run_with_rotation do_setup ;;
      setup-profile) run_with_rotation do_setup_profile "${1:-android}" ;;
      build-debug) run_with_rotation do_build_debug ;;
      build-release) run_with_rotation do_build_release ;;
      restore-cache) run_with_rotation do_restore_cache ;;
      preview) run_with_rotation do_preview "$@" ;;
      custom) run_with_rotation do_custom "$@" ;;
    esac
    ;;
  accounts|save-cache|fetch-latest|find-pull|stop|clean-remote)
    resolve_gcloud 0
    resolve_accounts 0
    case "$ACTION" in
      accounts) do_accounts ;;
      save-cache) do_save_cache ;;
      fetch-latest) do_fetch_latest ;;
      find-pull) do_find_pull "$@" ;;
      stop) do_stop ;;
      clean-remote) do_clean_remote ;;
    esac
    ;;
  *) echo "Unknown action: $ACTION (probe|setup|setup-profile|accounts|quota|quota-reset|build-debug|build-release|save-cache|restore-cache|fetch-latest|find-pull|preview|custom|stop|clean-remote)" >&2; exit 2 ;;
esac
