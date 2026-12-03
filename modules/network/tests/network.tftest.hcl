mock_provider "google" {}

variables {
  project = "proj-a"
  name    = "upwind-abcde"
}

run "defaults" {
  command = plan

  assert {
    condition     = google_compute_network.project.name == "upwind-abcde" && google_compute_network.project.auto_create_subnetworks == false
    error_message = "The network must take the given name and create no subnets of its own."
  }

  assert {
    condition     = google_compute_firewall.iap_ssh[0].source_ranges == toset(["35.235.240.0/20"]) && google_compute_firewall.iap_ssh[0].target_tags == toset(["ssh-enabled"])
    error_message = "IAP SSH must be allowed from IAP's range only, to instances tagged ssh-enabled."
  }
}

run "iap_ssh_disabled" {
  command = plan

  variables {
    enable_iap_ssh = false
  }

  assert {
    condition     = length(google_compute_firewall.iap_ssh) == 0
    error_message = "No IAP SSH rule when enable_iap_ssh is false."
  }
}
