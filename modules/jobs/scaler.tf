# One scaler for every scanner config in the project. It has no UPWIND_CONFIG_ID or GCP_MIG_REGION:
# their absence is what makes the scaler list the project's configs and scale them all.
resource "google_cloud_run_v2_job" "scaler" {
  name                = var.scaler_name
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
  depends_on = [google_secret_manager_secret_iam_member.accessor, google_compute_subnetwork_iam_member.cloud_run_network_user, google_compute_router_nat.jobs, google_cloud_run_v2_job.cleaner]
}

