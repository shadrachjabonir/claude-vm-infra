output "internal_ip" {
  description = "Internal IP. The VM has no external IP; reach it over Tailscale or IAP."
  value       = google_compute_instance.claude_vm.network_interface[0].network_ip
}

output "ssh_command" {
  description = "Run from a machine where gcloud is signed in."
  value       = "gcloud compute ssh ${google_compute_instance.claude_vm.name} --zone ${var.zone} --project ${var.project_id} --tunnel-through-iap"
}
