#!/usr/bin/env bash
# Turn the provisioned claude-vm into a reusable instance template.
#   PROJECT=shadrach-playground ./scripts/build-image.sh
#
# Uses a machine image (not the Compute Engine images registry) to hold the disk contents,
# then an instance template that points at that machine image.
#
# Optional env: ZONE (default us-central1-a), VM (default claude-vm),
#               TEMPLATE (default claude-vm-template), KEEP_LOGIN=1.
# KEEP_LOGIN=1 keeps the Claude and gcloud sign-in in the machine image. The image then holds
# credentials: keep the project private.
#
# This stops claude-vm briefly (the phone session drops for a few minutes).
set -euo pipefail

: "${PROJECT:?set PROJECT, e.g. PROJECT=shadrach-playground}"
ZONE="${ZONE:-us-central1-a}"
VM="${VM:-claude-vm}"
TEMPLATE="${TEMPLATE:-claude-vm-template}"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
MACHINE_IMAGE="claude-vm-$STAMP"
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "1/5 cleaning machine-specific state on $VM"
gcloud compute scp --zone "$ZONE" --project "$PROJECT" "$HERE/image-clean.sh" "$VM:/tmp/image-clean.sh"
gcloud compute ssh "$VM" --zone "$ZONE" --tunnel-through-iap --project "$PROJECT" --command \
  "sudo KEEP_LOGIN=${KEEP_LOGIN:-0} bash /tmp/image-clean.sh && sudo shutdown -h now" || true

echo "2/5 waiting for $VM to stop"
until [ "$(gcloud compute instances describe "$VM" --zone "$ZONE" --project "$PROJECT" --format='value(status)')" = "TERMINATED" ]; do
  sleep 5
done

echo "3/5 creating machine image $MACHINE_IMAGE"
gcloud compute machine-images create "$MACHINE_IMAGE" \
  --project "$PROJECT" \
  --source-instance "$VM" --source-instance-zone "$ZONE" \
  --storage-location us \
  --description "claude-vm machine image built $STAMP"

echo "4/5 creating instance template $TEMPLATE from $MACHINE_IMAGE"
gcloud compute instance-templates delete "$TEMPLATE" --project "$PROJECT" --quiet >/dev/null 2>&1 || true
gcloud compute instance-templates create "$TEMPLATE" \
  --project "$PROJECT" \
  --source-machine-image "$MACHINE_IMAGE" \
  --machine-type e2-micro \
  --boot-disk-type pd-standard \
  --boot-disk-size 30GB \
  --tags claude-vm \
  --no-address \
  --maintenance-policy MIGRATE \
  --provisioning-model STANDARD \
  --service-account "${SA_NAME:-claude-vm-sa}@$PROJECT.iam.gserviceaccount.com" \
  --scopes cloud-platform \
  --metadata "vm-user=shadrachjabonir,claude-model=claude-haiku-5-5,project-id=$PROJECT" \
  --metadata-from-file "startup-script=$HERE/provision.sh"

echo "5/5 starting $VM again"
gcloud compute instances start "$VM" --zone "$ZONE" --project "$PROJECT"

echo "Done. Template: $TEMPLATE (machine image $MACHINE_IMAGE). New VMs: ./scripts/create-vm.sh <name>"
