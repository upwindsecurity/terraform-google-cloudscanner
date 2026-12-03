provider "google" {
  project        = var.project
  access_token   = var.access_token
  default_labels = merge(var.default_labels, var.labels)
}

# One network per orchestrator project, shared by every outpost scanner in it and by the project's jobs.
# Each of them adds its own subnet, and the router and NAT it needs, so this holds only what they share.
resource "google_compute_network" "project" {
  name                    = var.name
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"
}

resource "google_compute_firewall" "iap_ssh" {
  count = var.enable_iap_ssh ? 1 : 0

  name      = "${var.name}-iap-ssh"
  network   = google_compute_network.project.self_link
  direction = "INGRESS"
  priority  = 1000

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # IAP's TCP forwarding range only, never public addresses.
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["ssh-enabled"]
}
