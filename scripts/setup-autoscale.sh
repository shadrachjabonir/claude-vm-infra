#!/usr/bin/env bash
# Launch a clone of claude-vm when its CPU reaches 90%.
#
#   PROJECT=shadrach-playground ./scripts/setup-autoscale.sh
#
# Creates, in $PROJECT:
#   - service account claude-autoscale-sa: may create VMs, and may act as claude-vm-sa
#   - Pub/Sub topic claude-vm-cpu-hot
#   - Cloud Monitoring alert: CPU >= 90% for 5 minutes on VMs labelled claude-autoscale=true
#   - Cloud Function launch-clone (gen2): creates VM claude-vm-test2 from claude-vm-template
#
# Safety:
#   - At most one clone: the function does nothing if claude-vm-test2 already exists.
#   - The clone does not carry the claude-autoscale label, so it cannot launch another clone.
#   - The clone is a second e2-micro and bills at normal rates while it runs.
#
# claude-vm is NOT labelled unless you pass ENABLE_PRIME_LABEL=1 (label-only change, no restart).
# Test VMs can be labelled by hand:  gcloud compute instances add-labels claude-vm-test1 --labels claude-autoscale=true --zone us-central1-a
set -euo pipefail

: "${PROJECT:?set PROJECT, e.g. PROJECT=shadrach-playground}"
REGION="${REGION:-us-central1}"
ZONE="${ZONE:-us-central1-a}"
PRIME="${PRIME:-claude-vm}"
TOPIC="${TOPIC:-claude-vm-cpu-hot}"
FN="${FN:-launch-clone}"
SA_NAME="claude-autoscale-sa"
SA="$SA_NAME@$PROJECT.iam.gserviceaccount.com"
VM_SA="claude-vm-sa@$PROJECT.iam.gserviceaccount.com"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../autoscale"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

gcloud services enable monitoring.googleapis.com pubsub.googleapis.com cloudfunctions.googleapis.com cloudbuild.googleapis.com run.googleapis.com eventarc.googleapis.com artifactregistry.googleapis.com compute.googleapis.com iam.googleapis.com --project "$PROJECT"

gcloud iam service-accounts describe "$SA" --project "$PROJECT" >/dev/null 2>&1 ||
  gcloud iam service-accounts create "$SA_NAME" --project "$PROJECT" --display-name "claude clone launcher"
gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA" \
  --role roles/compute.instanceAdmin.v1 --condition=None >/dev/null
gcloud iam service-accounts add-iam-policy-binding "$VM_SA" --project "$PROJECT" \
  --member "serviceAccount:$SA" --role roles/iam.serviceAccountUser >/dev/null

gcloud pubsub topics describe "$TOPIC" --project "$PROJECT" >/dev/null 2>&1 ||
  gcloud pubsub topics create "$TOPIC" --project "$PROJECT"

# Cloud Monitoring needs its notification service agent to publish to the topic.
gcloud beta services identity create --service monitoring.googleapis.com --project "$PROJECT" >/dev/null 2>&1 || true
PROJECT_NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
MON_AGENT="service-$PROJECT_NUMBER@gcp-sa-monitoring-notification.iam.gserviceaccount.com"
gcloud pubsub topics add-iam-policy-binding "$TOPIC" --project "$PROJECT" \
  --member "serviceAccount:$MON_AGENT" --role roles/pubsub.publisher >/dev/null

CHANNEL="$(gcloud beta monitoring channels list --project "$PROJECT" \
  --filter="displayName=\"$TOPIC\"" --format='value(name)' | head -n1)"
if [ -z "$CHANNEL" ]; then
  cat > "$WORK/channel.json" <<EOF
{"type": "pubsub", "displayName": "$TOPIC", "labels": {"topic": "projects/$PROJECT/topics/$TOPIC"}}
EOF
  CHANNEL="$(gcloud beta monitoring channels create --project "$PROJECT" \
    --channel-content-from-file="$WORK/channel.json" --format='value(name)')"
fi
echo "notification channel: $CHANNEL"

POLICY_NAME="claude-autoscale: CPU >= 90%"
if gcloud monitoring policies list --project "$PROJECT" --filter="displayName=\"$POLICY_NAME\"" \
  --format='value(name)' | grep -q .; then
  echo "alert policy already exists, not creating another"
else
  sed "s#__CHANNEL__#$CHANNEL#" "$SRC/alert-policy.json" > "$WORK/policy.json"
  gcloud monitoring policies create --project "$PROJECT" --policy-from-file="$WORK/policy.json" >/dev/null
  echo "alert policy created"
fi

gcloud functions deploy "$FN" --gen2 --project "$PROJECT" --region "$REGION" \
  --runtime python312 --source "$SRC" --entry-point launch_clone \
  --trigger-topic "$TOPIC" --service-account "$SA" \
  --set-env-vars "PROJECT_ID=$PROJECT,ZONE=$ZONE,TEMPLATE=claude-vm-template,CLONE_NAME=claude-vm-test2" \
  --memory 256Mi --max-instances 1

if [ "${ENABLE_PRIME_LABEL:-0}" = "1" ]; then
  gcloud compute instances add-labels "$PRIME" --zone "$ZONE" --project "$PROJECT" \
    --labels claude-autoscale=true
  echo "labelled $PRIME (label only, no restart)"
else
  echo "$PRIME not labelled. Re-run with ENABLE_PRIME_LABEL=1 to enable autoscale for it."
fi

echo "Done. The clone needs claude-vm-template first: PROJECT=$PROJECT ./scripts/build-image.sh"
