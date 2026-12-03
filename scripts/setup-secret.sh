#!/usr/bin/env bash
# One-time setup: a service account for the VMs, and a Secret Manager secret that holds the
# Claude sign-in (~/.claude/.credentials.json from a VM where you ran `claude` and /login).
#
#   PROJECT=shadrach-playground CREDS_FILE=/path/to/.credentials.json ./scripts/setup-secret.sh
#
# The credentials file is uploaded to Secret Manager and never written into this repo.
# Delete the local copy after uploading.
set -euo pipefail

: "${PROJECT:?set PROJECT}"
: "${CREDS_FILE:?set CREDS_FILE to the .credentials.json you want to store}"
SECRET="${SECRET:-claude-vm-credentials}"
SA_NAME="${SA_NAME:-claude-vm-sa}"
SA_EMAIL="$SA_NAME@$PROJECT.iam.gserviceaccount.com"

gcloud services enable secretmanager.googleapis.com iam.googleapis.com --project "$PROJECT"

gcloud iam service-accounts describe "$SA_EMAIL" --project "$PROJECT" >/dev/null 2>&1 ||
  gcloud iam service-accounts create "$SA_NAME" --project "$PROJECT" --display-name "claude-vm"

gcloud secrets describe "$SECRET" --project "$PROJECT" >/dev/null 2>&1 ||
  gcloud secrets create "$SECRET" --project "$PROJECT" --replication-policy automatic

gcloud secrets versions add "$SECRET" --project "$PROJECT" --data-file "$CREDS_FILE"

gcloud secrets add-iam-policy-binding "$SECRET" --project "$PROJECT" \
  --member "serviceAccount:$SA_EMAIL" --role roles/secretmanager.secretAccessor

echo "Done. Secret $SECRET holds the sign-in; $SA_EMAIL can read it."
echo "Delete your local copy of $CREDS_FILE now."
