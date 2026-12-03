#!/usr/bin/env bash
# Turn the provisioned claude-vm into a reusable custom image in the claude-vm family.
#   PROJECT=shadrach-playground ./scripts/build-image.sh
# Optional: ZONE (default us-central1-a), VM (default claude-vm), KEEP_LOGIN=1.
# KEEP_LOGIN=1 keeps the Claude and gcloud sign-in in the image. The image then holds credentials: keep it private.
set -euo pipefail

: "${PROJECT:?set PROJECT, e.g. PROJECT=shadrach-playground}"
ZONE="${ZONE:-us-central1-a}"
VM="${VM:-claude-vm}"
FAMILY="${FAMILY:-claude-vm}"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
IMAGE="$FAMILY-$STAMP"
HERE="$(cd "$(dirname "$0")" && pwd)"

echo "1/4 cleaning machine-specific state on $VM"
gcloud compute scp --zone "$ZONE" --project "$PROJECT" "$HERE/image-clean.sh" "$VM:/tmp/image-clean.sh"
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command \
  "sudo KEEP_LOGIN=${KEEP_LOGIN:-0} bash /tmp/image-clean.sh && sudo shutdown -h now" || true

echo "2/4 waiting for $VM to stop"
until [ "$(gcloud compute instances describe "$VM" --zone "$ZONE" --project "$PROJECT" --format='value(status)')" = "TERMINATED" ]; do
  sleep 5
done

echo "3/4 creating image $IMAGE in family $FAMILY"
gcloud compute images create "$IMAGE" \
  --project "$PROJECT" \
  --source-disk "$VM" --source-disk-zone "$ZONE" \
  --family "$FAMILY" \
  --storage-location us \
  --description "claude-vm reusable image built $STAMP"

echo "4/4 starting $VM again"
gcloud compute instances start "$VM" --zone "$ZONE" --project "$PROJECT"

echo "Done. Image: $IMAGE (family $FAMILY). Reuse it with: terraform apply -var use_custom_image=true"
