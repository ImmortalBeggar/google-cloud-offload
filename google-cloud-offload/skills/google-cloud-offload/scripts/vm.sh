#!/usr/bin/env bash
# vm.sh — Manage a GCP Always Free e2-micro VM via gcloud.
set -euo pipefail

GCLOUD="${GCLOUD_BIN:-$(command -v gcloud || true)}"
[ -x "$GCLOUD" ] || GCLOUD="$HOME/google-cloud-sdk/bin/gcloud"
if [ -z "$GCLOUD" ] || [ ! -x "$GCLOUD" ]; then
  echo "ERROR: gcloud not found." >&2
  exit 2
fi

ACCOUNT="${GSHELL_ACCOUNT:-${GCLOUD_ACCOUNT:-}}"
ACC_FLAG=()
if [ -n "$ACCOUNT" ]; then
  ACC_FLAG=(--account="$ACCOUNT")
fi

ACTION="${1:-status}"
shift || true

is_free_zone() {
  case "$1" in
    us-west1-*|us-central1-*|us-east1-*) return 0 ;;
    *) return 1 ;;
  esac
}

require_project() {
  local p
  p="${CLOUDSDK_CORE_PROJECT:-$("$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} config get-value core/project 2>/dev/null | tail -1 || true)}"
  if [ -z "$p" ] || [ "$p" = "(unset)" ]; then
    echo "OFFLOAD_ERR=NO_GCP_PROJECT: no GCP project configured (run: gcloud config set project <PROJECT_ID>; Compute Engine VMs require billing verification once)." >&2
    exit 2
  fi
}

run_vm() {
  require_project
  local errlog rc=0
  errlog="$(mktemp "${TMPDIR:-/tmp}/vm_err.XXXXXX")"
  if command -v timeout >/dev/null 2>&1 && [ "${GSH_TIMEOUT:-0}" -gt 0 ] 2>/dev/null; then
    timeout "${GSH_TIMEOUT}" "$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} "$@" 2>"$errlog" || rc=$?
  else
    "$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} "$@" 2>"$errlog" || rc=$?
  fi
  [ -s "$errlog" ] && cat "$errlog" >&2
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 124 ] || { [ -s "$errlog" ] && grep -qiE 'timed out|timeout|connection closed|connection reset|could not resolve|network is unreachable' "$errlog"; }; then
      echo "OFFLOAD_ERR=NETWORK: 2G/network timeout talking to GCP VM." >&2
      rm -f "$errlog"; return 10
    elif [ -s "$errlog" ] && grep -qiE 'billing|permission_denied|reauth|auth login|unauthorized' "$errlog"; then
      echo "OFFLOAD_ERR=AUTH_OR_POLICY: GCP auth or Billing Account required for Compute Engine." >&2
      rm -f "$errlog"; return 11
    fi
  fi
  rm -f "$errlog"
  return "$rc"
}

case "$ACTION" in
  status)
    run_vm compute instances list --format="table(name,zone,machineType.basename(),status,networkInterfaces[0].accessConfigs[0].natIP)"
    ;;
  create)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    if ! is_free_zone "$ZONE"; then
      echo "WARN: '$ZONE' is NOT in GCP Always Free regions (us-west1, us-central1, us-east1) and may incur charges!" >&2
      echo "Set FORCE_NON_FREE_ZONE=1 to override." >&2
      [ "${FORCE_NON_FREE_ZONE:-0}" = "1" ] || exit 3
    fi
    echo "Creating Always Free e2-micro VM '$VM_NAME' in '$ZONE'..."
    run_vm compute instances create "$VM_NAME" \
      --zone="$ZONE" \
      --machine-type=e2-micro \
      --boot-disk-size=30GB \
      --boot-disk-type=pd-standard \
      --image-family=debian-12 \
      --image-project=debian-cloud
    ;;
  start)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    run_vm compute instances start "$VM_NAME" --zone="$ZONE"
    ;;
  stop)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    run_vm compute instances stop "$VM_NAME" --zone="$ZONE"
    ;;
  ssh)
    require_project
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    "$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} compute ssh "$VM_NAME" --zone="$ZONE"
    ;;
  exec)
    CMD="${1:?Usage: vm.sh exec <command> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    run_vm compute ssh "$VM_NAME" --zone="$ZONE" --command="$CMD"
    ;;
  bg)
    JOB="${1:?Usage: vm.sh bg <job_name> <command> [vm_name] [zone]}"
    CMD="${2:?Usage: vm.sh bg <job_name> <command> [vm_name] [zone]}"
    VM_NAME="${3:-antigem-free-vm}"
    ZONE="${4:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    B64_CMD="$(printf '%s' "$CMD" | base64 | tr -d '\n')"
    run_vm compute ssh "$VM_NAME" --zone="$ZONE" --command="mkdir -p /tmp/offload-jobs && rm -f '/tmp/offload-jobs/$SAFE_JOB.rc' && nohup sh -c 'echo $B64_CMD | base64 -d | bash; echo \$? > /tmp/offload-jobs/$SAFE_JOB.rc' > '/tmp/offload-jobs/$SAFE_JOB.log' 2>&1 < /dev/null & echo STARTED job=$SAFE_JOB pid=\$!"
    ;;
  job-status)
    JOB="${1:?Usage: vm.sh job-status <job_name> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    run_vm compute ssh "$VM_NAME" --zone="$ZONE" --command="if [ -f '/tmp/offload-jobs/$SAFE_JOB.rc' ]; then echo \"DONE exit=\$(cat '/tmp/offload-jobs/$SAFE_JOB.rc')\"; else echo 'RUNNING'; fi; tail -15 '/tmp/offload-jobs/$SAFE_JOB.log' 2>/dev/null || echo 'NO_LOG'"
    ;;
  job-log)
    JOB="${1:?Usage: vm.sh job-log <job_name> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    SAFE_JOB="$(printf '%s' "$JOB" | tr -c 'A-Za-z0-9_.-' '_')"
    run_vm compute ssh "$VM_NAME" --zone="$ZONE" --command="tail -60 '/tmp/offload-jobs/$SAFE_JOB.log' 2>/dev/null || echo 'NO_LOG'"
    ;;
  *)
    echo "Usage: vm.sh {status|create|start|stop|ssh|exec|bg|job-status|job-log} ..." >&2
    exit 1
    ;;
esac
