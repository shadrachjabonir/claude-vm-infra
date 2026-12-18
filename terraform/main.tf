terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

locals {
  boot_image = var.use_custom_image ? "projects/${var.project_id}/global/images/family/${var.image_family}" : "debian-cloud/debian-12"
}

# Free tier: one non-preemptible e2-micro per month in us-west1, us-central1 or us-east1,
# up to 30 GB standard persistent disk, and an ephemeral (not reserved) external IP.
resource "google_compute_instance" "claude_vm" {
  name         = var.instance_name
  machine_type = "e2-micro"
  zone         = var.zone
  tags         = ["claude-vm"]

  boot_disk {
    initialize_params {
      image = local.boot_image
      size  = 30
      type  = "pd-standard"
    }
  }

  network_interface {
    network = "default"
    # No external IP: egress goes through Cloud NAT claude-vm-nat (see README).
  }

  scheduling {
    provisioning_model  = "STANDARD"
    preemptible         = false
    automatic_restart   = true
    on_host_maintenance = "MIGRATE"
  }

  metadata = {
    vm-user              = var.vm_user
    claude-code-version  = var.claude_code_version
    claude-model         = var.claude_model
    enable-oslogin       = "TRUE"
    project-id           = var.project_id
  }

  # Runs on every boot; provision.sh is idempotent.
  metadata_startup_script = file("${path.module}/../scripts/provision.sh")

  service_account {
    email  = "claude-vm-sa@${var.project_id}.iam.gserviceaccount.com"
    scopes = ["cloud-platform"]
  }

  allow_stopping_for_update = true
}
