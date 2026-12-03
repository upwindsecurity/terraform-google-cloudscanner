locals {
  images = {
    scaler  = var.public_uri_domain == "upwind.io" ? "us-east1-docker.pkg.dev/upwindsecurity/images/cloudscanner/scaler:latest" : "us-east1-docker.pkg.dev/upwindsecurity/images-dev/cloudscanner/scaler:latest"
    cleaner = var.public_uri_domain == "upwind.io" ? "us-east1-docker.pkg.dev/upwindsecurity/images/cloudscanner/gcpcleaner:latest" : "us-east1-docker.pkg.dev/upwindsecurity/images-dev/cloudscanner/gcpcleaner:latest"
  }

  # The cleaner takes a go-common region name, in which dev regions are prefixed.
  cleaner_upwind_region = var.public_uri_domain == "upwind.dev" ? "dev-${var.upwind_infra_region}" : var.upwind_infra_region

  attach_subnet = var.vpc_egress != "" && var.custom_vpc == null
  # All-traffic egress sends Google API and Upwind calls through the network too, so it needs NAT.
  # Private-ranges egress reaches them directly and needs none. A custom network routes out itself.
  nat = local.attach_subnet && var.vpc_egress == "ALL_TRAFFIC"

  vpc_egress = var.vpc_egress == "" ? null : {
    network    = var.custom_vpc != null ? var.custom_vpc.network : data.google_compute_network.project[0].id
    subnetwork = var.custom_vpc != null ? var.custom_vpc.subnetwork : google_compute_subnetwork.jobs[0].id
    egress     = var.vpc_egress
  }

  jobs = {
    scaler  = google_cloud_run_v2_job.scaler
    cleaner = google_cloud_run_v2_job.cleaner
  }
}

provider "google" {
  project        = var.project
  access_token   = var.access_token
  default_labels = merge(var.default_labels, var.labels)
}

### Network

data "google_compute_network" "project" {
  count = local.attach_subnet ? 1 : 0
  name  = var.network
}

# The jobs' slice of the project network, outside every region's reserved block (modules/main/regions.tf).
# Cloud Run holds its egress addresses here for 1-2 hours after the jobs are deleted, blocking deletion:
# re-run the destroy once they are released.
resource "google_compute_subnetwork" "jobs" {
  count = local.attach_subnet ? 1 : 0

  name          = var.name
  region        = var.region
  network       = data.google_compute_network.project[0].self_link
  ip_cidr_range = var.subnet_ip_cidr_range

  lifecycle {
    ignore_changes = [log_config]
  }
}

resource "google_compute_router" "jobs" {
  count = local.nat ? 1 : 0

  name    = var.name
  region  = var.region
  network = data.google_compute_network.project[0].self_link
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
}

### Cleaner

# Deletes the scan disks scans leave in this project, and the snapshots they leave in the customer's projects.
resource "google_cloud_run_v2_job" "cleaner" {
  name                = var.cleaner_name
  location            = var.region
  deletion_protection = false

  # Only needed to satisfy the constraints/run.allowedBinaryAuthorizationPolicies org policy.
  dynamic "binary_authorization" {
    for_each = var.binary_authorization_policy == "" ? [] : [1]
    content {
      use_default = var.binary_authorization_policy == "default" ? true : null
      policy      = var.binary_authorization_policy == "default" ? null : var.binary_authorization_policy
    }
  }

  template {
    template {
      containers {
        image = local.images.cleaner

        resources {
          limits = {
            memory = "512Mi"
            cpu    = "1"
          }
        }

        env {
          name  = "GCP_PROJECT_ID"
          value = var.project
        }

        env {
          name  = "UPWIND_REGION"
          value = local.cleaner_upwind_region
        }

        env {
          name  = "DRY_RUN"
          value = "false"
        }

        env {
          name  = "CUSTOMER_CREDENTIALS"
          value = var.is_saas ? "wif" : "adc"
        }

        env {
          name = "UPWIND_AUTH_CLIENT_ID"
          value_source {
            secret_key_ref {
              secret  = var.client_id_secret
              version = var.secret_version
            }
          }
        }

        env {
          name = "UPWIND_AUTH_CLIENT_SECRET"
          value_source {
            secret_key_ref {
              secret  = var.client_secret_secret
              version = var.secret_version
            }
          }
        }
      }

      dynamic "vpc_access" {
        for_each = local.vpc_egress == null ? [] : [local.vpc_egress]
        content {
          network_interfaces {
            network    = vpc_access.value.network
            subnetwork = vpc_access.value.subnetwork
          }
          egress = vpc_access.value.egress
        }
      }

      # Retries come from the next scheduled run.
      max_retries = 0
      # Above the cleaner's own 240s run budget, so it can stop new deletes and log its summary first.
      timeout = "300s"

      service_account = var.cleaner_service_account_email
    }

    parallelism = 1
    task_count  = 1
  }

  # SaaS: the cleaner runs as the scaler's account and reads the secrets through its grant.
  depends_on = [google_secret_manager_secret_iam_member.accessor]
}

### Scaler

# One scaler for every scanner config in the project. It has no UPWIND_CONFIG_ID or GCP_MIG_REGION:
# their absence is what makes the scaler list the project's configs and scale them all.
resource "google_cloud_run_v2_job" "scaler" {
  name                = var.scaler_name
  location            = var.region
  deletion_protection = false

  dynamic "binary_authorization" {
    for_each = var.binary_authorization_policy == "" ? [] : [1]
    content {
      use_default = var.binary_authorization_policy == "default" ? true : null
      policy      = var.binary_authorization_policy == "default" ? null : var.binary_authorization_policy
    }
  }

  template {
    template {
      containers {
        image = local.images.scaler

        resources {
          limits = {
            memory = "512Mi"
            cpu    = "1"
          }
        }

        env {
          name  = "GCP_PROJECT_ID"
          value = var.project
        }

        env {
          name  = "UPWIND_IO"
          value = var.public_uri_domain
        }

        env {
          name  = "UPWIND_INFRA_REGION"
          value = var.upwind_infra_region
        }

        env {
          name  = "UPWIND_ONBOARDING_VERSION"
          value = "1"
        }

        env {
          name = "UPWIND_AUTH_CLIENT_ID"
          value_source {
            secret_key_ref {
              secret  = var.client_id_secret
              version = var.secret_version
            }
          }
        }

        env {
          name = "UPWIND_AUTH_CLIENT_SECRET"
          value_source {
            secret_key_ref {
              secret  = var.client_secret_secret
              version = var.secret_version
            }
          }
        }
      }

      dynamic "vpc_access" {
        for_each = local.vpc_egress == null ? [] : [local.vpc_egress]
        content {
          network_interfaces {
            network    = vpc_access.value.network
            subnetwork = vpc_access.value.subnetwork
          }
          egress = vpc_access.value.egress
        }
      }

      max_retries = 1
      timeout     = "300s"

      service_account = var.scaler_service_account_email
    }

    parallelism = 1
    task_count  = 1
  }

  # The scaler deletes no scan disks or snapshots, so it must never exist without the cleaner.
  depends_on = [google_secret_manager_secret_iam_member.accessor, google_cloud_run_v2_job.cleaner]
}

### Schedules and grants

resource "google_cloud_scheduler_job" "jobs" {
  for_each = { scaler = "*/10 * * * *", cleaner = "0 * * * *" } # The cleaner hourly: nothing is old enough to delete any sooner

  name     = "${local.jobs[each.key].name}-scheduler"
  region   = var.region
  schedule = each.value

  http_target {
    http_method = "POST"
    uri         = "https://run.googleapis.com/v2/projects/${var.project}/locations/${local.jobs[each.key].location}/jobs/${local.jobs[each.key].name}:run"

    oauth_token {
      service_account_email = var.scaler_service_account_email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [google_cloud_run_v2_job_iam_member.invoker]
}

# The SaaS hub account holds neither grant; the outpost scaler account holds both project-wide.
resource "google_cloud_run_v2_job_iam_member" "invoker" {
  for_each = var.is_saas ? local.jobs : {}

  name     = each.value.name
  location = each.value.location
  role     = "roles/run.invoker"
  member   = "serviceAccount:${var.scaler_service_account_email}"
}

resource "google_secret_manager_secret_iam_member" "accessor" {
  for_each = var.is_saas ? toset([var.client_id_secret, var.client_secret_secret]) : toset([])

  project   = var.project
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${var.scaler_service_account_email}"
}
