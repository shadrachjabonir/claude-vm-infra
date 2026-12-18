# claude-vm infrastructure

Terraform for the free-tier GCP VM `claude-vm` that runs `claude remote-control` (reachable from claude.ai/code on a phone), plus a way to turn a provisioned VM into a reusable instance template.

## Free-tier limits this respects
- One `e2-micro` per month, only in us-west1, us-central1 or us-east1 (enforced by a variable check).
- Boot disk 30 GB `pd-standard`.
- No external IP (owner, Dec 18): the VM is reached only over Tailscale and IAP SSH, and goes out through Cloud NAT `claude-vm-nat` on the `default` network. NAT is billed (about $0.0014/hr per VM, $0.005/hr for the NAT IP, $0.045/GiB), roughly $4-5 a month for claude-vm.
- Machine image storage is NOT in the free tier. It is a small monthly charge; delete old machine images you do not need.

## What the VM ends up with
- Claude Code installed (`@anthropic-ai/claude-code`).
- Default model `claude-haiku-5-5` in `~/.claude/settings.json` and `ANTHROPIC_MODEL`.
- systemd service `claude-rc.service`: runs `claude remote-control --name claude-vm` in a tmux session, starts at boot, restarts forever.
- `claude-rc-watchdog.timer`: every 5 minutes restarts `claude-rc` if it is not active.
- journald capped at 200 MB.

## Steps

1. Prerequisites: Terraform >= 1.5 and `gcloud` signed in with access to the project.
   ```bash
   gcloud auth application-default login
   ```
2. Configure:
   ```bash
   cd terraform
   cp terraform.tfvars.example terraform.tfvars   # edit if needed
   ```
3. If the VM already exists (created earlier by hand), import it instead of creating a duplicate:
   ```bash
   terraform init
   terraform import google_compute_instance.claude_vm projects/shadrach-playground/zones/us-central1-a/instances/claude-vm
   ```
4. Create or update the VM:
   ```bash
   terraform plan
   terraform apply
   ```
   The startup script (`scripts/provision.sh`) runs on boot and installs everything. Check progress with:
   ```bash
   gcloud compute ssh claude-vm --zone us-central1-a --tunnel-through-iap --command 'sudo tail -f /var/log/claude-vm-provision.log'
   ```
5. One-time sign-in (cannot be automated, no secrets in this repo). SSH in and log in once as the VM user:
   ```bash
   gcloud compute ssh claude-vm --zone us-central1-a --tunnel-through-iap
   claude            # follow the login prompt, then exit
   sudo systemctl restart claude-rc
   ```
   `claude-vm` should then appear at claude.ai/code.
6. Build the reusable image from the provisioned VM:
   ```bash
   KEEP_LOGIN=1 PROJECT=shadrach-playground ./scripts/build-image.sh
   ```
   This stops the VM briefly (the phone session drops for a few minutes), creates a machine image `claude-vm-<timestamp>` (the disk contents), then instance template `claude-vm-template` that points at it, and starts the VM again. No Compute Engine images registry is used.

   `KEEP_LOGIN=1` keeps the Claude sign-in (`~/.claude/.credentials.json`) and the gcloud login inside the machine image, so a VM built from it is already signed in. **That makes the image sensitive: anyone who can read it can use your accounts. Keep the image project private and do not share it.** Without `KEEP_LOGIN=1` the credentials are removed and each new VM needs step 5 once.
7. Create new VMs from the template (see below).
   ```bash
   ```
   (The `use_custom_image` option in Terraform still points at the old image family. Use `create-vm.sh` instead.)
   ```
   With `KEEP_LOGIN=1` the new VM is already signed in; otherwise do step 5 once on the new VM.

## Create another VM from the template (claude-vm2, ...)

```bash
git clone https://github.com/shadrachjabonir/claude-vm-infra && cd claude-vm-infra
PROJECT=shadrach-playground ./scripts/create-vm.sh claude-vm2
```

The script checks the `claude-vm-template` instance template, warns about the free tier, asks you to type `yes`, then creates the VM. The new VM boots from the template, runs `provision.sh`, and starts `claude remote-control` under the name you passed. The Claude sign-in comes from the template when it was built with `KEEP_LOGIN=1`.

**Free tier:** only one e2-micro (and 30 GB of standard disk) is free per month for the whole project. A second VM is billed at normal rates while it runs. Stop or delete `claude-vm` if you want to stay free. Set `YES=1` to skip the prompt in automation.

## Network: no public IP
claude-vm, its template and its clones have no external IP. One-time setup of the NAT they use (already done in shadrach-playground):
```bash
gcloud compute routers create claude-vm-router --network default --region us-central1
gcloud compute routers nats create claude-vm-nat --router claude-vm-router --region us-central1 \
  --auto-allocate-nat-external-ips --nat-all-subnet-ip-ranges --enable-logging --log-filter=ERRORS_ONLY
```
SSH with `--tunnel-through-iap`, or over Tailscale.

## Notes
- Pin `claude_code_version` in `terraform.tfvars` once you have a version you want to keep. The default `latest` is fine for a first run.
- Changing `metadata_startup_script` (`scripts/provision.sh`) re-runs on the next boot, not immediately.
