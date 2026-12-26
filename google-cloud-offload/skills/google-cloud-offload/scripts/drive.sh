#!/usr/bin/env bash
# drive.sh — Offload/sync files to Google Drive via rclone.
set -euo pipefail

REMOTE="${GDRIVE_REMOTE:-gdrive}"
ACTION="${1:-status}"
shift || true

if ! command -v rclone >/dev/null 2>&1; then
  echo "ERROR: rclone not found (install via 'pkg install rclone' on Termux or 'apt install rclone')." >&2
  exit 2
fi

run_rclone() {
  local errlog rc=0
  errlog="$(mktemp "${TMPDIR:-/tmp}/rclone_err.XXXXXX")"
  rclone "$@" 2>"$errlog" || rc=$?
  [ -s "$errlog" ] && cat "$errlog" >&2
  if [ "$rc" -ne 0 ] && [ -s "$errlog" ] && grep -qiE 'invalid_grant|token expired|empty token' "$errlog"; then
    echo "HINT: Google Drive OAuth token expired or missing. Re-authorize in one tap:" >&2
    echo "  rclone config reconnect ${REMOTE}:" >&2
  fi
  rm -f "$errlog"
  return "$rc"
}

case "$ACTION" in
  status)
    JSON=0
    [ "${1:-}" = "--json" ] && JSON=1
    if rclone listremotes | grep -q "^${REMOTE}:"; then
      if [ "$JSON" = "1" ]; then
        if run_rclone about "${REMOTE}:" --json; then
          exit 0
        fi
        echo '{"status":"error","reason":"missing_or_expired_token"}' >&2
        exit 2
      else
        if run_rclone about "${REMOTE}:"; then
          echo "OK: rclone remote '${REMOTE}:' is configured and authorized."
        else
          echo "ERROR: rclone remote '${REMOTE}:' has no valid OAuth token. Re-run: wizard.sh --auth-drive" >&2
          exit 2
        fi
      fi
    else
      [ "$JSON" = "1" ] && echo '{"status":"missing_remote"}' >&2
      echo "WARN: rclone remote '${REMOTE}:' not found. Run: wizard.sh --auth-drive" >&2
      exit 2
    fi
    ;;
  push)
    SRC="${1:?Usage: drive.sh push <local_path> [remote_dir]}"
    DEST="${2:-antigem-offload}"
    [ -e "$SRC" ] || { echo "ERROR: local path not found: $SRC" >&2; exit 2; }
    run_rclone copy "$SRC" "${REMOTE}:${DEST}" --progress
    ;;
  push-tar)
    SRC="${1:?Usage: drive.sh push-tar <local_dir> [remote_dir]}"
    DEST="${2:-antigem-offload}"
    [ -e "$SRC" ] || { echo "ERROR: local path not found: $SRC" >&2; exit 2; }
    ABS_SRC="$(cd "$(dirname "$SRC")" && pwd)/$(basename "$SRC")"
    NAME="$(basename "$ABS_SRC" | tr -c 'A-Za-z0-9_.-' '_').tar.gz"
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gdrive-push.XXXXXX")"
    TMP_ARC="${TMP_DIR}/${NAME}"
    trap 'rm -rf "$TMP_DIR"' EXIT
    tar -czf "$TMP_ARC" -C "$(dirname "$ABS_SRC")" "$(basename "$ABS_SRC")"
    run_rclone copy "$TMP_ARC" "${REMOTE}:${DEST}" --progress
    echo "OK: archived and uploaded ${NAME} -> ${REMOTE}:${DEST}"
    ;;
  pull)
    SRC="${1:?Usage: drive.sh pull <remote_path> [local_dir]}"
    DEST="${2:-.}"
    mkdir -p "$DEST"
    run_rclone copy "${REMOTE}:${SRC}" "$DEST" --progress
    ;;
  pull-tar)
    SRC="${1:?Usage: drive.sh pull-tar <remote_archive> [local_dir]}"
    DEST="${2:-.}"
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gdrive-pull.XXXXXX")"
    mkdir -p "$DEST"
    trap 'rm -rf "$TMP_DIR"' EXIT
    run_rclone copy "${REMOTE}:${SRC}" "$TMP_DIR" --progress
    ARC_FILE="$TMP_DIR/$(basename "$SRC")"
    [ -f "$ARC_FILE" ] || { echo "ERROR: remote archive not found: ${REMOTE}:${SRC}" >&2; exit 1; }
    tar -xzf "$ARC_FILE" -C "$DEST"
    echo "OK: extracted $(basename "$SRC") -> $DEST"
    ;;
  ls)
    DIR="${1:-antigem-offload}"
    run_rclone ls "${REMOTE}:${DIR}"
    ;;
  *)
    echo "Usage: drive.sh {status [--json]|push|push-tar|pull|pull-tar|ls}" >&2
    exit 1
    ;;
esac
