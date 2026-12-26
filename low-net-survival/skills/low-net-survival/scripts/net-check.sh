#!/usr/bin/env bash
# net-check.sh — Tiny (<=64 KB) network speed & connectivity probe (OFFLINE / LOW_2G / GOOD).
# Usage: net-check.sh [--json] [url]
set -euo pipefail

JSON=0
if [ "${1:-}" = "--json" ]; then
  JSON=1; shift
fi

URL="${1:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"
stats=""
rc=0
stats="$(curl -fsSL -r 0-65535 --max-filesize 131072 -o /dev/null --max-time 6 -w '%{time_connect} %{speed_download}' "$URL" 2>/dev/null)" || rc=$?

if [ "$rc" -ne 0 ] || [ -z "$stats" ]; then
  if [ "$JSON" = "1" ]; then
    printf '{"net_mode":"OFFLINE","connect_s":null,"speed_kbs":0,"recommendation":"Use offline/local AntiGem tools; avoid Cloud calls and browser OAuth."}\n'
  else
    echo "NET_MODE=OFFLINE"
    echo "RECOMMENDATION: Network unreachable. Use offline/local AntiGem tools; avoid Cloud calls and browser OAuth."
  fi
  exit 10
fi

awk -v stats="$stats" -v json="$JSON" 'BEGIN {
  split(stats, a, " ")
  t_conn = a[1] + 0
  kb_s = (a[2] + 0) / 1024.0
  mode = (t_conn > 1.2 || kb_s < 32.0) ? "LOW_2G" : "GOOD"
  rec = (mode == "LOW_2G") ? "Slow 2G link detected. Avoid browser OAuth; prefer offline AntiGem, delta sync, GSH_TIMEOUT=90, detached VM jobs, tar-batched Drive, or --text fetches." : "Connection is healthy for Cloud offload."
  if (json == 1) {
    printf "{\"net_mode\":\"%s\",\"connect_s\":%.2f,\"speed_kbs\":%.1f,\"recommendation\":\"%s\"}\n", mode, t_conn, kb_s, rec
  } else {
    printf "NET_MODE=%s connect_s=%.2f speed_kbs=%.1f\n", mode, t_conn, kb_s
    if (mode == "LOW_2G") {
      printf "RECOMMENDATION: %s\n", rec
    }
  }
}'
