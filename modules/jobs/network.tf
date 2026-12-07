# The jobs' slice of the project network.
# Cloud Run holds its egress addresses here for 1-2 hours after the jobs leave it, blocking deletion:
# re-run the apply or destroy once they are released.
# create_before_destroy on the subnet, router and NAT, with the jobs depending on the NAT, makes
# dropping vpc_egress move the jobs off them before deleting them; otherwise the jobs keep the subnet
# and lose the NAT. It means a replacement creates before deleting, which the fixed names allow only
# because subnets and routers are regional and a region change is the replacement these see.
resource "google_compute_subnetwork" "jobs" {
  count = local.attach_subnet ? 1 : 0

  name          = var.name
  region        = var.region
  network       = local.network_id
  ip_cidr_range = var.subnet_ip_cidr_range
  # Keeps the jobs' Google API calls off the NAT under ALL_TRAFFIC.
  private_ip_google_access = true

  lifecycle {
    create_before_destroy = true
    ignore_changes        = [log_config]
  }
}

resource "google_compute_router" "jobs" {
  count = local.nat ? 1 : 0

  name    = var.name
  region  = var.region
  network = local.network_id

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_compute_router_nat" "jobs" {
  count = local.nat ? 1 : 0

  name                               = var.name
  router                             = google_compute_router.jobs[0].name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.jobs[0].id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

data "google_project" "jobs" {
  count      = local.grant_custom_subnet ? 1 : 0
  project_id = var.project
}

# A Shared VPC subnet lives in the host project, so Cloud Run's agent in this project needs networkUser on it.
resource "google_compute_subnetwork_iam_member" "cloud_run_network_user" {
  count = local.grant_custom_subnet ? 1 : 0

  project    = local.custom_subnet.project
  region     = local.custom_subnet.region
  subnetwork = local.custom_subnet.name
  role       = "roles/compute.networkUser"
  member     = "serviceAccount:service-${data.google_project.jobs[0].number}@serverless-robot-prod.iam.gserviceaccount.com"
}
