#!/usr/bin/env bash
# tailscale-vm.sh — Install Tailscale + Mosh on a GCP Always Free e2-micro VM
# for stable DNS and cell-tower roaming SSH survival on trains/2G.
# Never run Tailscale inside Google Cloud Shell (no TUN device, violates ToS).
set -euo pipefail

GCLOUD="${GCLOUD_BIN:-$(command -v gcloud || true)}"
[ -x "$GCLOUD" ] || GCLOUD="$HOME/google-cloud-sdk/bin/gcloud"
if [ -z "$GCLOUD" ] || [ ! -x "$GCLOUD" ]; then
  echo "ERROR: gcloud not found." >&2
  exit 2
fi

ACCOUNT="${GSHELL_ACCOUNT:-${GCLOUD_ACCOUNT:-}}"
ACC_FLAG=()
[ -n "$ACCOUNT" ] && ACC_FLAG=(--account="$ACCOUNT")

VM_NAME="${1:-antigem-free-vm}"
ZONE="${2:-us-west1-b}"

GCP_PROJ="${CLOUDSDK_CORE_PROJECT:-$("$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} config get-value core/project 2>/dev/null | tail -1 || true)}"
if [ -z "$GCP_PROJ" ] || [ "$GCP_PROJ" = "(unset)" ]; then
  echo "ERROR: no GCP project configured (run: gcloud config set project <PROJECT_ID>)." >&2
  exit 2
fi

echo "Installing Tailscale + Mosh on '$VM_NAME' ($ZONE)..."
"$GCLOUD" ${ACC_FLAG[@]+"${ACC_FLAG[@]}"} compute ssh "$VM_NAME" --zone="$ZONE" \
  --command="curl -fsSL https://tailscale.com/install.sh | sh && sudo apt-get update -qq && sudo apt-get install -y -qq mosh && sudo tailscale up --ssh --advertise-exit-node"
