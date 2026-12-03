locals {
  subnet_ip_cidr_range = "192.168.16.0/20"

  # Where the scanner's instances attach: the customer's network, the project network from
  # modules/network with a subnet of this scanner's own, or (legacy) a network of its own.
  use_project_network = var.network != ""
  own_network         = var.custom_network == "" && !local.use_project_network

  network_data = var.custom_network != "" ? data.google_compute_network.custom_network[0] : (
    local.use_project_network ? data.google_compute_network.project_network[0] : null
  )
  subnet_data = var.custom_network != "" ? one(data.google_compute_subnetwork.custom_subnet) : null
}

data "google_compute_network" "custom_network" {
  count   = var.custom_network != "" ? 1 : 0
  project = local.network_project
  name    = var.custom_network
}

data "google_compute_subnetwork" "custom_subnet" {
  count   = var.custom_network != "" && var.custom_subnet != "" ? 1 : 0
  project = local.network_project
  name    = var.custom_subnet
  region  = var.region
}

data "google_compute_network" "project_network" {
  count   = local.use_project_network ? 1 : 0
  project = local.project
  name    = var.network
}

# The other subnets in the project network, in any region since no two may overlap. Read through the
# network so the deployment role needs no compute.subnetworks.list. This scanner's own is left out, so
# it never counts its own range as taken.
data "google_compute_subnetwork" "taken" {
  for_each = toset([for l in flatten(data.google_compute_network.project_network[*].subnetworks_self_links) : l
    if !endswith(l, "/regions/${var.region}/subnetworks/upwind-${var.scanner_id}")
  ])
  self_link = each.value
}

locals {
  taken_ranges = [for s in data.google_compute_subnetwork.taken : s.ip_cidr_range]
  # The search for a free /20 starts at a slot derived from the scanner id, so scanners installed at
  # the same time, which cannot see each other's subnets, rarely pick the same one.
  slot_offset = parseint(substr(sha256(var.scanner_id), 0, 4), 16) % 64
  free_ranges = local.use_project_network && contains(keys(local.reserved_blocks), var.region) ? [
    for i in range(64) : cidrsubnet(local.reserved_blocks[var.region], 6, (local.slot_offset + i) % 64)
    if !contains(local.taken_ranges, cidrsubnet(local.reserved_blocks[var.region], 6, (local.slot_offset + i) % 64))
  ] : []
}

# This scanner's slice of the project network: a free /20 of its region's reserved block. Named apart
# from the legacy subnet so a scanner can move onto the project network while its old subnet still exists.
resource "google_compute_subnetwork" "scanner" {
  count         = local.use_project_network ? 1 : 0
  project       = local.project
  name          = "upwind-${var.scanner_id}"
  network       = data.google_compute_network.project_network[0].self_link
  ip_cidr_range = try(local.free_ranges[0], null)
  region        = var.region

  lifecycle {
    # The range is picked once, at creation: it must not move when another scanner's subnet is removed.
    # Flow logs are the customer's to enable on this subnet, and the deployment role cannot update subnetworks.
    ignore_changes = [ip_cidr_range, log_config]
    precondition {
      condition     = contains(keys(local.reserved_blocks), var.region)
      error_message = "Region ${var.region} has no reserved range in the project network. Add it to regions.tf."
    }
    precondition {
      condition     = length(local.free_ranges) > 0
      error_message = "The ${var.region} block of network ${var.network} has no free /20 left for another scanner."
    }
  }
}

resource "google_compute_router" "scanner" {
  count   = local.use_project_network ? 1 : 0
  project = local.project
  name    = "upwind-${var.scanner_id}"
  network = data.google_compute_network.project_network[0].self_link
  region  = var.region
}

resource "google_compute_router_nat" "scanner" {
  count                              = local.use_project_network ? 1 : 0
  project                            = local.project
  name                               = "upwind-${var.scanner_id}"
  router                             = google_compute_router.scanner[0].name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"
  min_ports_per_vm                   = var.min_nat_ports_per_vm
  subnetwork {
    name                    = google_compute_subnetwork.scanner[0].id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

# Legacy: a network of the scanner's own, when neither network nor custom_network is set.

resource "google_compute_network" "cloudscanner_network" {
  count                   = local.own_network ? 1 : 0
  project                 = local.project
  name                    = "upwind-network-${var.scanner_id}"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "cloudscanner_subnetwork" {
  count         = local.own_network ? 1 : 0
  project       = local.project
  name          = "upwind-subnet-${var.scanner_id}"
  network       = google_compute_network.cloudscanner_network[0].self_link
  ip_cidr_range = local.subnet_ip_cidr_range
  region        = var.region

  # Flow logs are the customer's to enable on this subnet, and the deployment role cannot update subnetworks.
  lifecycle {
    ignore_changes = [log_config]
  }
}

resource "google_compute_router" "cloudscanner_router" {
  count   = local.own_network ? 1 : 0
  project = local.project
  name    = "upwind-router-${var.scanner_id}"
  network = google_compute_network.cloudscanner_network[0].self_link
  region  = var.region
}

resource "google_compute_router_nat" "cloudscanner_router_nat" {
  count                              = local.own_network ? 1 : 0
  project                            = local.project
  name                               = "upwind-nat-${var.scanner_id}"
  router                             = google_compute_router.cloudscanner_router[0].name
  region                             = google_compute_router.cloudscanner_router[0].region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"
  min_ports_per_vm                   = var.min_nat_ports_per_vm
  subnetwork {
    name                    = google_compute_subnetwork.cloudscanner_subnetwork[0].id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

# The project network has its own IAP SSH rule (modules/network), and custom networks manage theirs.
resource "google_compute_firewall" "cloudscanner_fw_iap_ssh" {
  count     = var.enable_iap_ssh && local.own_network ? 1 : 0
  project   = local.project
  name      = "upwind-fw-${var.scanner_id}-iap-ssh"
  network   = local.network
  direction = "INGRESS"

  # Allow SSH from IAP ranges only
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # Allow IAP forwarding only (not public IP addresses)
  source_ranges = ["35.235.240.0/20"]

  # Target specific instances
  target_tags = ["ssh-enabled"]
  priority    = 1000

  depends_on = [google_compute_network.cloudscanner_network]
}
