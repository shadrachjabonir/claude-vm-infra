output "external_ip" {
  description = "Ephemeral external IP. It can change after a stop/start."
  value       = google_compute_instance.claude_vm.network_interface[0].access_config[0].nat_ip
}

output "ssh_command" {
  description = "Run from a machine where gcloud is signed in."
  value       = "gcloud compute ssh ${google_compute_instance.claude_vm.name} --zone ${var.zone} --project ${var.project_id}"
}
