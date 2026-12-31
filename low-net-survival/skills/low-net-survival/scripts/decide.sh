#!/usr/bin/env bash
# decide.sh — Zero-token, deterministic Cloud vs Offline decision engine.
# Evaluates task type, network mode (<=64 KB probe), phone RAM/disk/battery, and project size.
#
# Usage:
#   decide.sh [--json] [--skip-net] <task_type> [project_dir]
#   task_type: small-edit | lint | unit-test | apk-build | build-apk | clean-build | ml-gpu | large-download | persistent-server
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JSON=0
SKIP_NET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --json) JSON=1; shift ;;
    --skip-net) SKIP_NET=1; shift ;;
    -h|--help)
      sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) break ;;
  esac
done

TASK="${1:?Usage: decide.sh [--json] [--skip-net] <task_type> [project_dir]}"
PROJ="${2:-$PWD}"

# 1. Phone telemetry (zero network, <10ms)
MEM_FREE_MB="$(awk '/MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)"
DISK_FREE_MB="$(df -Pm "$PROJ" 2>/dev/null | awk 'NR==2{print $4}' || echo 2048)"
BATT_PCT="-1"
if [ -r /sys/class/power_supply/battery/capacity ]; then
  BATT_PCT="$(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo -1)"
fi

PROJ_KB=0
if [ -d "$PROJ" ]; then
  PROJ_KB="$(du -sk --exclude=.git --exclude=build --exclude=node_modules --exclude=.gradle "$PROJ" 2>/dev/null | awk '{print $1}' || echo 0)"
fi

# 2. Network check (<=64 KB)
NET_MODE="UNKNOWN"
SPEED_KBS="0"
if [ "$SKIP_NET" = "0" ]; then
  net_out=""
  net_rc=0
  net_out="$(bash "$SCRIPT_DIR/net-check.sh" 2>/dev/null)" || net_rc=$?
  if [ "$net_rc" -eq 10 ]; then
    NET_MODE="OFFLINE"
  else
    NET_MODE="$(printf '%s\n' "$net_out" | awk -F'[= ]' '/^NET_MODE=/{print $2; exit}')"
    SPEED_KBS="$(printf '%s\n' "$net_out" | sed -n 's/.*speed_kbs=\([0-9.]*\).*/\1/p' | head -1)"
    NET_MODE="${NET_MODE:-GOOD}"
    SPEED_KBS="${SPEED_KBS:-0}"
  fi
fi

# 3. Deterministic cost/reliability decision
DECISION="LOCAL_OFFLINE"
REASON=""

case "$TASK" in
  small-edit|lint|unit-test)
    DECISION="LOCAL_OFFLINE"
    REASON="Lightweight task ($TASK): running locally avoids 10-30s Cloud Shell wake-up and upload overhead."
    ;;
  persistent-server)
    if [ "$NET_MODE" = "OFFLINE" ]; then
      DECISION="LOCAL_OFFLINE"
      REASON="Network is OFFLINE; test locally first and deploy to Always Free e2-micro VM once online (never Cloud Shell)."
    else
      DECISION="CLOUD_VM"
      REASON="Persistent servers must run on GCP Always Free e2-micro VM (never Cloud Shell, which auto-suspends and bans daemons)."
    fi
    ;;
  ml-gpu)
    if [ "$NET_MODE" = "OFFLINE" ]; then
      DECISION="LOCAL_OFFLINE"
      REASON="Network is OFFLINE; draft/test small tensors locally and push to Colab once online."
    else
      DECISION="COLAB"
      REASON="GPU/ML training belongs on Google Colab free T4 GPU rather than phone CPU or Cloud Shell."
    fi
    ;;
  large-download)
    if [ "$NET_MODE" = "OFFLINE" ]; then
      DECISION="LOCAL_OFFLINE"
      REASON="Network is OFFLINE; defer downloads until signal returns."
    elif [ "$NET_MODE" = "LOW_2G" ] || [ "${DISK_FREE_MB:-2048}" -lt 1024 ]; then
      DECISION="CLOUD_SHELL"
      REASON="On $NET_MODE (phone free disk ${DISK_FREE_MB} MB), fetch large files on Cloud Shell/VM datacenter fiber or use aria2c -c."
    else
      DECISION="LOCAL_OFFLINE"
      REASON="Network is GOOD and phone has ${DISK_FREE_MB} MB free; resumable aria2c/curl locally is simplest."
    fi
    ;;
  apk-build|build-apk|clean-build|gradle-build)
    if [ "$NET_MODE" = "OFFLINE" ]; then
      DECISION="LOCAL_OFFLINE"
      REASON="Network is OFFLINE; build locally with AntiGem/Termux."
    elif [ "$NET_MODE" = "LOW_2G" ] && [ "${MEM_FREE_MB:-2048}" -ge 1800 ] && [ "${DISK_FREE_MB:-2048}" -ge 1500 ]; then
      DECISION="LOCAL_OFFLINE"
      REASON="On LOW_2G (${SPEED_KBS} KB/s) with ample phone RAM (${MEM_FREE_MB} MB) & disk (${DISK_FREE_MB} MB), local build saves 2G data/timeouts (or use Cloud delta sync if battery <=20%)."
    elif [ "${MEM_FREE_MB:-2048}" -lt 1500 ] || [ "${DISK_FREE_MB:-2048}" -lt 1500 ] || { [ "$BATT_PCT" -ge 0 ] && [ "$BATT_PCT" -le 25 ]; } || [ "$TASK" = "clean-build" ]; then
      DECISION="CLOUD_SHELL"
      REASON="Offload $TASK to Cloud Shell (RAM=${MEM_FREE_MB}MB, disk=${DISK_FREE_MB}MB, batt=${BATT_PCT}%, net=${NET_MODE}, proj=${PROJ_KB}KB); use delta sync on 2G."
    else
      DECISION="LOCAL_OFFLINE"
      REASON="Phone has enough resources (RAM=${MEM_FREE_MB}MB, disk=${DISK_FREE_MB}MB) for incremental $TASK without Cloud round-trip."
    fi
    ;;
  *)
    DECISION="LOCAL_OFFLINE"
    REASON="Unknown task '$TASK'; defaulting to safe local execution."
    ;;
esac

if [ "$JSON" = "1" ]; then
  python3 - "$DECISION" "$REASON" "$TASK" "$NET_MODE" "$SPEED_KBS" "$MEM_FREE_MB" "$DISK_FREE_MB" "$BATT_PCT" "$PROJ_KB" <<'PY'
import json, sys
d, r, t, nm, spd, mem, dsk, bat, pkb = sys.argv[1:]
print(json.dumps({
    "decision": d,
    "reason": r,
    "task": t,
    "telemetry": {
        "net_mode": nm,
        "speed_kbs": float(spd),
        "mem_avail_mb": int(mem),
        "disk_free_mb": int(dsk),
        "battery_pct": int(bat),
        "project_kb": int(pkb),
    },
}))
PY
else
  echo "DECISION=$DECISION"
  echo "REASON: $REASON"
  echo "TELEMETRY: net=$NET_MODE speed_kbs=$SPEED_KBS mem_mb=$MEM_FREE_MB disk_mb=$DISK_FREE_MB batt=${BATT_PCT}% proj_kb=$PROJ_KB"
fi
