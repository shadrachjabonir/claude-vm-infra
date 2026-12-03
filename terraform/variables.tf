variable "project_id" {
  description = "GCP project that hosts the VM, e.g. shadrach-playground."
  type        = string
}

variable "region" {
  description = "Free-tier region for the e2-micro."
  type        = string
  default     = "us-central1"
  validation {
    condition     = contains(["us-west1", "us-central1", "us-east1"], var.region)
    error_message = "Free tier e2-micro is only free in us-west1, us-central1 or us-east1."
  }
}

variable "zone" {
  description = "Zone inside the region, e.g. us-central1-a."
  type        = string
  default     = "us-central1-a"
}

variable "instance_name" {
  description = "VM name. Also the name shown in claude.ai/code."
  type        = string
  default     = "claude-vm"
}

variable "vm_user" {
  description = "Linux user that runs claude remote-control. Must match the OS Login user you SSH as."
  type        = string
  default     = "shadrachjabonir"
}

variable "claude_code_version" {
  description = "Version of @anthropic-ai/claude-code to install. Pin it (e.g. 1.2.3) for reproducible images."
  type        = string
  default     = "latest"
}

variable "claude_model" {
  description = "Default model for Claude on this VM."
  type        = string
  default     = "claude-haiku-5-5"
}

variable "use_custom_image" {
  description = "false: build from Debian 12. true: build from the image family made by scripts/build-image.sh."
  type        = bool
  default     = false
}

variable "image_family" {
  description = "Image family to boot from when use_custom_image is true."
  type        = string
  default     = "claude-vm"
}
