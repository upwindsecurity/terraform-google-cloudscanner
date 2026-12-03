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

  # Built rather than looked up, so a network created in the same apply needs no read at plan time.
  network_id = "projects/${var.project}/global/networks/${var.network}"

  vpc_egress = var.vpc_egress == "" ? null : {
    network    = var.custom_vpc != null ? var.custom_vpc.network : local.network_id
    subnetwork = var.custom_vpc != null ? var.custom_vpc.subnetwork : google_compute_subnetwork.jobs[0].id
    egress     = var.vpc_egress
  }

  custom_subnet       = try(regex("^projects/(?P<project>[^/]+)/regions/(?P<region>[^/]+)/subnetworks/(?P<name>[^/]+)$", var.custom_vpc.subnetwork), null)
  grant_custom_subnet = var.vpc_egress != "" && try(local.custom_subnet.project != var.project, false)

  # Only needed to satisfy the constraints/run.allowedBinaryAuthorizationPolicies org policy.
  binary_authorization = var.binary_authorization_policy == "" ? [] : [{
    use_default = var.binary_authorization_policy == "default" ? true : null
    policy      = var.binary_authorization_policy == "default" ? null : var.binary_authorization_policy
  }]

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

# SaaS only. Outpost accounts get run.invoker, the secret grants and disk/snapshot delete from
# terraform-gcp-onboarding (modules/_shared/iam, and the snapshot deleter role in modules/folder and modules/multiproject).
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
