#!/usr/bin/env bash
# bundle.sh — Ultra-compact 2G git diff/patch packer (<5 KB) for syncing edits
# without pushing or cloning entire repositories over slow cellular links.
#
# Usage:
#   bundle.sh pack [repo_dir] [out_patch_gz]   # pack uncommitted + unpushed diff as .patch.gz
#   bundle.sh apply <patch_gz> [repo_dir]     # apply packed patch cleanly
set -euo pipefail

ACTION="${1:-help}"
shift || true

case "$ACTION" in
  pack)
    REPO="${1:-$PWD}"
    OUT="${2:-${TMPDIR:-/tmp}/changes-$(basename "$REPO").patch.gz}"
    git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
      echo "ERROR: not a git repository: $REPO" >&2
      exit 2
    }
    TMP_PATCH="${TMPDIR:-/tmp}/.raw_$$.patch"
    trap 'rm -f "$TMP_PATCH"' EXIT
    {
      git -C "$REPO" diff HEAD 2>/dev/null || git -C "$REPO" diff
    } > "$TMP_PATCH"
    if [ ! -s "$TMP_PATCH" ]; then
      echo "NO_CHANGES: working tree matches HEAD."
      exit 0
    fi
    gzip -9 -c "$TMP_PATCH" > "$OUT"
    BYTES="$(wc -c < "$OUT" | tr -d ' ')"
    echo "PACKED=$OUT bytes=$BYTES"
    ;;
  apply)
    PATCH_GZ="${1:?Usage: bundle.sh apply <patch_gz> [repo_dir]}"
    REPO="${2:-$PWD}"
    [ -f "$PATCH_GZ" ] || { echo "ERROR: file not found: $PATCH_GZ" >&2; exit 2; }
    gunzip -c "$PATCH_GZ" | git -C "$REPO" apply --stat --apply -
    echo "APPLIED=$PATCH_GZ -> $REPO"
    ;;
  help|*)
    sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
    ;;
esac
