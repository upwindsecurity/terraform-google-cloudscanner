mock_provider "google" {
  override_data {
    target = data.google_compute_network.project_network[0]
    values = {
      id        = "projects/proj-abc/global/networks/upwind-abcde"
      self_link = "https://www.googleapis.com/compute/v1/projects/proj-abc/global/networks/upwind-abcde"

      subnetworks_self_links = []
    }
  }
}
mock_provider "null" {}

variables {
  upwind_organization_id       = "org_abcde"
  scanner_id                   = "ucsc-abc123"
  cloudscanner_sa_email        = "upwind-cs-abcde@proj-a.iam.gserviceaccount.com"
  cloudscanner_scaler_sa_email = "upwind-scaler-abcde@proj-a.iam.gserviceaccount.com"
  upwind_orchestrator_project  = "proj-abc"
  network                      = "upwind-abcde"
  region                       = "europe-west1"
  availability_zones           = ["europe-west1-b"]
  create_scaler                = false
}

run "scanner_gets_its_own_subnet_router_and_nat_in_the_project_network" {
  command = plan

  assert {
    condition     = length(google_compute_network.cloudscanner_network) == 0 && length(google_compute_firewall.cloudscanner_fw_iap_ssh) == 0
    error_message = "A scanner on the project network must create no network or firewall rule of its own."
  }

  assert {
    condition = (
      google_compute_subnetwork.scanner[0].network == data.google_compute_network.project_network[0].self_link &&
      google_compute_subnetwork.scanner[0].ip_cidr_range == "10.4.240.0/20" &&
      google_compute_subnetwork.scanner[0].region == "europe-west1"
    )
    error_message = "The scanner's subnet must be its id's /20 of its region's reserved block, in the project network."
  }

  assert {
    condition     = google_compute_router.scanner[0].network == data.google_compute_network.project_network[0].self_link && google_compute_router_nat.scanner[0].region == "europe-west1"
    error_message = "The scanner must have its own router and NAT in its region of the project network."
  }

  assert {
    condition = alltrue([for t in google_compute_region_instance_template.cloudscanner_inst_templates :
      t.network_interface[0].network == data.google_compute_network.project_network[0].self_link
    ])
    error_message = "Workers must attach to the project network."
  }
}

run "taken_range_skipped" {
  command = plan

  override_data {
    target = data.google_compute_network.project_network[0]
    values = {
      id        = "projects/proj-abc/global/networks/upwind-abcde"
      self_link = "https://www.googleapis.com/compute/v1/projects/proj-abc/global/networks/upwind-abcde"
      subnetworks_self_links = [
        "https://www.googleapis.com/compute/v1/projects/proj-abc/regions/us-east1/subnetworks/upwind-ucsc-other",
        "https://www.googleapis.com/compute/v1/projects/proj-abc/regions/europe-west1/subnetworks/upwind-ucsc-abc123",
      ]
    }
  }

  override_data {
    target = data.google_compute_subnetwork.taken["https://www.googleapis.com/compute/v1/projects/proj-abc/regions/us-east1/subnetworks/upwind-ucsc-other"]
    values = { ip_cidr_range = "10.4.240.0/20" }
  }

  # Slot 15 is held by a subnet in another region, which still counts: no two subnets may overlap.
  assert {
    condition     = google_compute_subnetwork.scanner[0].ip_cidr_range == "10.5.0.0/20" && !contains(keys(data.google_compute_subnetwork.taken), "https://www.googleapis.com/compute/v1/projects/proj-abc/regions/europe-west1/subnetworks/upwind-ucsc-abc123")
    error_message = "The scanner must take the next free /20 and never count its own subnet as taken."
  }
}

run "own_scaler_refused" {
  command = plan

  variables {
    create_scaler = true
  }

  expect_failures = [var.network]
}

run "region_without_reserved_block_refused" {
  command = plan

  variables {
    region             = "me-central2"
    availability_zones = ["me-central2-a"]
  }

  expect_failures = [google_compute_subnetwork.scanner]
}

run "network_and_custom_network_refused" {
  command = plan

  variables {
    custom_network = "customer-net"
  }

  expect_failures = [var.network]
}
