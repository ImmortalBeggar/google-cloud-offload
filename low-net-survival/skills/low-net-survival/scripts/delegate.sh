#!/usr/bin/env bash
# delegate.sh — Delegate an autonomous task (Antigravity CLI `agy`, or legacy `gemini`)
# to run detached on your Always Free e2-micro VM (recommended) or Cloud Shell (<15 min)
# so work finishes while your phone is offline in a train tunnel, returning a tiny (<2 KB) report.
#
# Usage:
#   delegate.sh doctor [--target=vm|shell] [vm_name] [zone]
#   delegate.sh run [--target=vm|shell] [--yolo] <job_name> "<prompt>" [vm_name] [zone]
#   delegate.sh status [--target=vm|shell] <job_name> [vm_name] [zone]
#   delegate.sh report [--target=vm|shell] <job_name> [vm_name] [zone]
#
# Safety:
#   Uses `agy -p ... --mode=plan --sandbox` by default (read-only/plan).
#   Passing --yolo enables `--mode=auto --dangerously-skip-permissions --sandbox`
#   and requires ALLOW_YOLO=1; ONLY use inside disposable /tmp sandboxes.
set -euo pipefail

ACTION="${1:-help}"
shift || true

TARGET="vm"
YOLO=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --target=*) TARGET="${1#--target=}"; shift ;;
    --yolo) YOLO=1; shift ;;
    -h|--help)
      sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) break ;;
  esac
done

find_gcloud() {
  if command -v gcloud >/dev/null 2>&1; then
    command -v gcloud
  elif [ -x "$HOME/google-cloud-sdk/bin/gcloud" ]; then
    echo "$HOME/google-cloud-sdk/bin/gcloud"
  else
    echo ""
  fi
}

run_remote() {
  local cmd="$1" vm="${2:-antigem-free-vm}" zone="${3:-us-west1-b}"
  local gc acc acc_flag=()
  gc="$(find_gcloud)"
  [ -n "$gc" ] || { echo "ERROR: gcloud not found." >&2; exit 2; }
  acc="${GSHELL_ACCOUNT:-${GCLOUD_ACCOUNT:-$("$gc" config get-value core/account 2>/dev/null | tail -1 || true)}}"
  [ -n "$acc" ] && acc_flag=(--account="$acc")

  if [ "$TARGET" = "vm" ]; then
    local vm_proj
    vm_proj="${CLOUDSDK_CORE_PROJECT:-$("$gc" ${acc_flag[@]+"${acc_flag[@]}"} config get-value core/project 2>/dev/null | tail -1 || true)}"
    if [ -z "$vm_proj" ] || [ "$vm_proj" = "(unset)" ]; then
      echo "ERROR: no GCP project configured for Compute Engine VM '$vm'." >&2
      echo "Set one with 'gcloud config set project <PROJECT_ID>' or use '--target=shell' for Cloud Shell (<15 min runs)." >&2
      exit 2
    fi
    "$gc" ${acc_flag[@]+"${acc_flag[@]}"} compute ssh "$vm" --zone="$zone" --command="$cmd"
  elif [ "$TARGET" = "shell" ]; then
    local proj_flag=() cur_proj
    cur_proj="$("$gc" config get-value core/project 2>/dev/null | tail -1 || true)"
    [[ "$cur_proj" =~ ^[0-9]+$ ]] && proj_flag=(--project="")
    "$gc" ${proj_flag[@]+"${proj_flag[@]}"} ${acc_flag[@]+"${acc_flag[@]}"} cloud-shell ssh --authorize-session --command="$cmd"
  else
    echo "ERROR: --target must be 'vm' or 'shell' (got '$TARGET')." >&2
    exit 2
  fi
}

case "$ACTION" in
  doctor)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    run_remote '
      if command -v agy >/dev/null 2>&1; then
        echo "CLI=agy ($(command -v agy))"
        agy usage 2>&1 | head -n 5 || true
      elif command -v gemini >/dev/null 2>&1; then
        echo "CLI=gemini ($(command -v gemini))"
      else
        echo "CLI=NONE (install Antigravity CLI `agy` or `gemini`)"
        exit 127
      fi
    ' "$VM_NAME" "$ZONE"
    ;;
  run)
    JOB="${1:?Usage: delegate.sh run [--target=vm|shell] [--yolo] <job_name> \"<prompt>\" [vm_name] [zone]}"
    PROMPT="${2:?Missing prompt}"
    VM_NAME="${3:-antigem-free-vm}"
    ZONE="${4:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    AGY_MODE_FLAGS="--mode=plan --sandbox"
    GEMINI_FLAGS=""
    if [ "$YOLO" = "1" ]; then
      if [ "${ALLOW_YOLO:-0}" != "1" ]; then
        echo "REFUSED: --yolo grants unattended tool execution on the remote host." >&2
        echo "Only use inside disposable /tmp sandboxes. Re-run with ALLOW_YOLO=1 to confirm." >&2
        exit 3
      fi
      AGY_MODE_FLAGS="--mode=auto --dangerously-skip-permissions --sandbox"
      GEMINI_FLAGS="--yolo"
    fi
    AGY_TIMEOUT_FLAG=""
    if [ "$TARGET" = "shell" ]; then
      AGY_TIMEOUT_FLAG="--print-timeout=12m"
      echo "WARN: Cloud Shell auto-suspends ~20-30 min after SSH disconnects. Use --target=vm for long offline runs." >&2
    fi
    REMOTE_DIR="/tmp/offload-delegated/$SAFE_JOB"
    PROMPT_Q="$(printf '%q' "$PROMPT")"
    INNER="mkdir -p '$REMOTE_DIR/work' && cd '$REMOTE_DIR/work' && if command -v agy >/dev/null 2>&1; then agy -p $PROMPT_Q $AGY_MODE_FLAGS $AGY_TIMEOUT_FLAG; elif command -v gemini >/dev/null 2>&1; then gemini -p $PROMPT_Q $GEMINI_FLAGS; else echo 'MISSING_AGY_AND_GEMINI_CLI'; exit 127; fi"
    CMD="mkdir -p '$REMOTE_DIR' && rm -f '$REMOTE_DIR/exit.rc' && nohup bash -c $(printf '%q' "$INNER; echo \$? > '$REMOTE_DIR/exit.rc'") > '$REMOTE_DIR/run.log' 2>&1 < /dev/null & echo DELEGATED job=$SAFE_JOB target=$TARGET pid=\$!"
    run_remote "$CMD" "$VM_NAME" "$ZONE"
    ;;
  status)
    JOB="${1:?Usage: delegate.sh status [--target=vm|shell] <job_name> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    REMOTE_DIR="/tmp/offload-delegated/$SAFE_JOB"
    run_remote "if [ -f '$REMOTE_DIR/exit.rc' ]; then echo \"DONE exit=\$(cat '$REMOTE_DIR/exit.rc')\"; else echo 'RUNNING_OR_STOPPED'; fi; tail -10 '$REMOTE_DIR/run.log' 2>/dev/null || echo 'NO_LOG'" "$VM_NAME" "$ZONE"
    ;;
  report)
    JOB="${1:?Usage: delegate.sh report [--target=vm|shell] <job_name> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    REMOTE_DIR="/tmp/offload-delegated/$SAFE_JOB"
    run_remote "echo '=== EXIT ==='; cat '$REMOTE_DIR/exit.rc' 2>/dev/null || echo 'STILL_RUNNING'; echo '=== REPORT (last 40 lines) ==='; tail -40 '$REMOTE_DIR/run.log' 2>/dev/null || echo 'NO_LOG'" "$VM_NAME" "$ZONE"
    ;;
  help|*)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    ;;
esac
