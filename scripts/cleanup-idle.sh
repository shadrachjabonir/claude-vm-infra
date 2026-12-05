#!/usr/bin/env bash
# Daily cleanup of idle billable resources in shadrach-playground.
# Default is DRY RUN: it prints what it would delete and changes nothing.
# Pass --execute to actually delete. Never touches claude-vm, its disk,
# machine images, the instance template, the launch-clone function,
# the CPU alert, the notification channel or the Pub/Sub topic.
set -euo pipefail

PROJECT="${PROJECT:-shadrach-playground}"
ZONE="${ZONE:-us-central1-a}"
KEEP_VM="claude-vm"
EXECUTE=0
if [[ "${1:-}" == "--execute" ]]; then EXECUTE=1; fi

run() {
  # run <description> <command...>
  local desc="$1"; shift
  if [[ $EXECUTE -eq 1 ]]; then
    echo "DELETE: $desc"
    "$@"
  else
    echo "DRY-RUN would delete: $desc"
  fi
}

echo "project=$PROJECT zone=$ZONE mode=$([[ $EXECUTE -eq 1 ]] && echo execute || echo dry-run)"

# 1. Stopped VMs other than claude-vm, skipping any running autoscale-labelled VM.
while read -r name status labels; do
  [[ -z "$name" ]] && continue
  [[ "$name" == "$KEEP_VM" ]] && continue
  if [[ "$status" == "RUNNING" && "$labels" == *"claude-autoscale=true"* ]]; then continue; fi
  if [[ "$status" == "TERMINATED" ]]; then
    run "instance $name (stopped) with its disks" \
      gcloud compute instances delete "$name" --zone "$ZONE" --project "$PROJECT" --delete-disks=all --quiet
  fi
done < <(gcloud compute instances list --project "$PROJECT" --format="value(name,status,labels)" 2>/dev/null | tr ';' ' ')

# 2. Disks not attached to any instance, except claude-vm's disk.
while read -r name zone; do
  [[ -z "$name" ]] && continue
  [[ "$name" == "$KEEP_VM" ]] && continue
  run "unattached disk $name in $zone" \
    gcloud compute disks delete "$name" --zone "$zone" --project "$PROJECT" --quiet
done < <(gcloud compute disks list --project "$PROJECT" --filter='-users:*' --format="value(name,zone.basename())" 2>/dev/null)

# 3. Snapshots. Every snapshot in the project is listed; none are needed by claude-vm.
while read -r name; do
  [[ -z "$name" ]] && continue
  run "snapshot $name" \
    gcloud compute snapshots delete "$name" --project "$PROJECT" --quiet
done < <(gcloud compute snapshots list --project "$PROJECT" --format="value(name)" 2>/dev/null)

# 4. Reserved static external IPs that are not in use.
while read -r name region; do
  [[ -z "$name" ]] && continue
  run "unattached static IP $name in $region" \
    gcloud compute addresses delete "$name" --region "$region" --project "$PROJECT" --quiet
done < <(gcloud compute addresses list --project "$PROJECT" --filter='status=RESERVED' --format="value(name,region.basename())" 2>/dev/null)

echo "done (mode: $([[ $EXECUTE -eq 1 ]] && echo execute || echo dry-run))"
