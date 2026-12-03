output "name" {
  description = "The network's name, to pass as network to modules/main and modules/jobs."
  value       = google_compute_network.project.name
}

output "id" {
  description = "The network's id (projects/<project>/global/networks/<name>)."
  value       = google_compute_network.project.id
}
