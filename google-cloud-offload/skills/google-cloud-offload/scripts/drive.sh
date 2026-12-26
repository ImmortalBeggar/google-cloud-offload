#!/usr/bin/env bash
# drive.sh — Offload/sync files to Google Drive via rclone.
set -euo pipefail

REMOTE="${GDRIVE_REMOTE:-gdrive}"
ACTION="${1:-status}"
shift || true

if ! command -v rclone >/dev/null 2>&1; then
  echo "ERROR: rclone not found. Install with: pkg install rclone" >&2
  exit 2
fi

case "$ACTION" in
  status)
    if rclone listremotes | grep -q "^${REMOTE}:"; then
      if rclone about "${REMOTE}:" >/dev/null 2>&1; then
        echo "OK: rclone remote '${REMOTE}:' is configured and authorized."
        rclone about "${REMOTE}:" 2>/dev/null || true
      else
        echo "ERROR: rclone remote '${REMOTE}:' has no valid OAuth token. Re-run: wizard.sh --auth-drive" >&2
        exit 2
      fi
    else
      echo "WARN: rclone remote '${REMOTE}:' not found. Run: wizard.sh --auth-drive" >&2
      exit 2
    fi
    ;;
  push)
    SRC="${1:?Usage: drive.sh push <local_path> [remote_dir]}"
    DEST="${2:-antigem-offload}"
    rclone copy "$SRC" "${REMOTE}:${DEST}" --progress
    ;;
  push-tar)
    SRC="${1:?Usage: drive.sh push-tar <local_dir> [remote_dir]}"
    DEST="${2:-antigem-offload}"
    NAME="$(basename "$SRC" | tr -c 'A-Za-z0-9_.-' '_').tar.gz"
    TMP_ARC="${TMPDIR:-/tmp}/${NAME}"
    trap 'rm -f "$TMP_ARC"' EXIT
    tar -czf "$TMP_ARC" -C "$(dirname "$SRC")" "$(basename "$SRC")"
    rclone copy "$TMP_ARC" "${REMOTE}:${DEST}" --progress
    echo "OK: archived and uploaded ${NAME} -> ${REMOTE}:${DEST}"
    ;;
  pull)
    SRC="${1:?Usage: drive.sh pull <remote_path> [local_dir]}"
    DEST="${2:-.}"
    rclone copy "${REMOTE}:${SRC}" "$DEST" --progress
    ;;
  pull-tar)
    SRC="${1:?Usage: drive.sh pull-tar <remote_archive> [local_dir]}"
    DEST="${2:-.}"
    TMP_DIR="${TMPDIR:-/tmp}/gdrive-pull-$$"
    mkdir -p "$TMP_DIR" "$DEST"
    trap 'rm -rf "$TMP_DIR"' EXIT
    rclone copy "${REMOTE}:${SRC}" "$TMP_DIR" --progress
    ARC_FILE="$TMP_DIR/$(basename "$SRC")"
    tar -xzf "$ARC_FILE" -C "$DEST"
    echo "OK: extracted $(basename "$SRC") -> $DEST"
    ;;
  ls)
    DIR="${1:-antigem-offload}"
    rclone ls "${REMOTE}:${DIR}"
    ;;
  *)
    echo "Usage: drive.sh {status|push|push-tar|pull|pull-tar|ls}" >&2
    exit 1
    ;;
esac
