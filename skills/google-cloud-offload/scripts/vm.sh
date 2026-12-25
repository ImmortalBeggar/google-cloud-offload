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

case "$ACTION" in
  status)
    "$GCLOUD" "${ACC_FLAG[@]}" compute instances list --format="table(name,zone,machineType.basename(),status,networkInterfaces[0].accessConfigs[0].natIP)"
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
    "$GCLOUD" "${ACC_FLAG[@]}" compute instances create "$VM_NAME" \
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
    "$GCLOUD" "${ACC_FLAG[@]}" compute instances start "$VM_NAME" --zone="$ZONE"
    ;;
  stop)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    "$GCLOUD" "${ACC_FLAG[@]}" compute instances stop "$VM_NAME" --zone="$ZONE"
    ;;
  ssh)
    VM_NAME="${1:-antigem-free-vm}"
    ZONE="${2:-us-west1-b}"
    "$GCLOUD" "${ACC_FLAG[@]}" compute ssh "$VM_NAME" --zone="$ZONE"
    ;;
  exec)
    CMD="${1:?Usage: vm.sh exec <command> [vm_name] [zone]}"
    VM_NAME="${2:-antigem-free-vm}"
    ZONE="${3:-us-west1-b}"
    "$GCLOUD" "${ACC_FLAG[@]}" compute ssh "$VM_NAME" --zone="$ZONE" --command="$CMD"
    ;;
  *)
    echo "Usage: vm.sh {status|create|start|stop|ssh|exec} ..." >&2
    exit 1
    ;;
esac
