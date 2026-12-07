# Deletes the scan disks scans leave in this project, and the snapshots they leave in the customer's projects.
resource "google_cloud_run_v2_job" "cleaner" {
  name                = var.cleaner_name
  location            = var.region
  deletion_protection = false

  dynamic "binary_authorization" {
    for_each = local.binary_authorization
    content {
      use_default = binary_authorization.value.use_default
      policy      = binary_authorization.value.policy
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
          value = tostring(var.dry_run)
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
  depends_on = [google_secret_manager_secret_iam_member.accessor, google_compute_subnetwork_iam_member.cloud_run_network_user, google_compute_router_nat.jobs]
}

