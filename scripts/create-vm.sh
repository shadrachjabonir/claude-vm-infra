#!/usr/bin/env bash
# Create a new VM from the claude-vm image family, e.g. claude-vm2.
#
#   PROJECT=shadrach-playground ./scripts/create-vm.sh claude-vm2
#
# Optional env: ZONE (default us-central1-a), VM_USER (default shadrachjabonir),
#               YES=1 to skip the cost prompt (for automation only).
#
# FREE TIER WARNING: the free tier covers ONE e2-micro, 30 GB of standard disk and
# 1 GB of egress per month, shared across the whole project. A second VM is billed at
# normal rates while it runs, and its disk counts against the same 30 GB free allowance.
# Stop or delete the other VM if you want to stay free.
set -euo pipefail

NAME="${1:-}"
: "${PROJECT:?set PROJECT, e.g. PROJECT=shadrach-playground}"
if [[ ! "$NAME" =~ ^[a-z]([a-z0-9-]{0,38}[a-z0-9])?$ ]]; then
  echo "usage: PROJECT=<project> $0 <vm-name>   (lowercase letters, digits, dashes)" >&2
  exit 1
fi
ZONE="${ZONE:-us-central1-a}"
VM_USER="${VM_USER:-shadrachjabonir}"
FAMILY="${FAMILY:-claude-vm}"
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "Checking image family $FAMILY in $PROJECT ..."
gcloud compute images describe-from-family "$FAMILY" --project "$PROJECT" --format='value(name)' >/dev/null

if gcloud compute instances describe "$NAME" --zone "$ZONE" --project "$PROJECT" >/dev/null 2>&1; then
  echo "A VM named $NAME already exists in $ZONE. Pick another name." >&2
  exit 1
fi

echo
echo "Existing e2-micro VMs in $PROJECT:"
gcloud compute instances list --project "$PROJECT" \
  --filter="machineType~e2-micro" --format="table(name,zone,status)" || true
echo
echo "FREE TIER WARNING: only one e2-micro (and 30 GB of standard disk) is free per month."
echo "$NAME will be billed at normal rates unless the other e2-micro is stopped or deleted."
if [ "${YES:-0}" != "1" ]; then
  read -r -p "Type yes to create $NAME in $ZONE: " answer
  [ "$answer" = "yes" ] || { echo "Cancelled."; exit 1; }
fi

echo "Creating $NAME from family $FAMILY ..."
gcloud compute instances create "$NAME" \
  --project "$PROJECT" \
  --zone "$ZONE" \
  --machine-type e2-micro \
  --image-family "$FAMILY" \
  --image-project "$PROJECT" \
  --boot-disk-type pd-standard \
  --boot-disk-size 30GB \
  --tags claude-vm \
  --maintenance-policy MIGRATE \
  --provisioning-model STANDARD \
  --metadata "vm-user=$VM_USER,rc-name=$NAME" \
  --metadata-from-file "startup-script=$HERE/provision.sh"

echo "Done. $NAME boots, runs provisioning, and starts claude remote-control as \"$NAME\"."
echo "Check the log with: gcloud compute ssh $NAME --zone $ZONE --project $PROJECT --command 'sudo tail /var/log/claude-vm-provision.log'"
