mock_provider "google" {}

variables {
  project                       = "proj-a"
  name                          = "upwind-jobs-abcde"
  network                       = "upwind-abcde"
  scaler_name                   = "upwind-scaler-abcde"
  scaler_service_account_email  = "upwind-scaler-abcde@proj-a.iam.gserviceaccount.com"
  cleaner_name                  = "upwind-cleaner-abcde"
  cleaner_service_account_email = "upwind-cs-abcde@proj-a.iam.gserviceaccount.com"
  client_id_secret              = "upwind-scanner-client-id-abcde"
  client_secret_secret          = "upwind-scanner-client-secret-abcde"
}

run "outpost_without_egress_policy" {
  command = plan

  assert {
    condition = (
      google_cloud_run_v2_job.scaler.template[0].template[0].service_account == "upwind-scaler-abcde@proj-a.iam.gserviceaccount.com" &&
      google_cloud_run_v2_job.cleaner.template[0].template[0].service_account == "upwind-cs-abcde@proj-a.iam.gserviceaccount.com"
    )
    error_message = "Each job must run as its own service account."
  }

  # The scaler runs in project mode only when neither of these is set.
  assert {
    condition     = alltrue([for e in google_cloud_run_v2_job.scaler.template[0].template[0].containers[0].env : !contains(["UPWIND_CONFIG_ID", "GCP_MIG_REGION"], e.name)])
    error_message = "The scaler must not set UPWIND_CONFIG_ID or GCP_MIG_REGION."
  }

  assert {
    condition = (
      { for e in google_cloud_run_v2_job.cleaner.template[0].template[0].containers[0].env : e.name => e.value if e.value != null } ==
      { GCP_PROJECT_ID = "proj-a", UPWIND_REGION = "us", DRY_RUN = "false", CUSTOMER_CREDENTIALS = "adc" }
    )
    error_message = "The outpost cleaner must reach customer projects as its own service account."
  }

  assert {
    condition = alltrue([for k, j in google_cloud_scheduler_job.jobs :
      j.http_target[0].uri == "https://run.googleapis.com/v2/projects/proj-a/locations/us-central1/jobs/upwind-${k}-abcde:run" &&
      j.http_target[0].oauth_token[0].service_account_email == "upwind-scaler-abcde@proj-a.iam.gserviceaccount.com"
    ])
    error_message = "Each Scheduler job must start its job as the scaler's account."
  }

  assert {
    condition     = length(google_cloud_run_v2_job_iam_member.invoker) == 0 && length(google_secret_manager_secret_iam_member.accessor) == 0
    error_message = "Outpost accounts already hold their grants project-wide."
  }

  assert {
    condition = (
      length(google_compute_subnetwork.jobs) == 0 && length(google_compute_router_nat.jobs) == 0 &&
      length(google_cloud_run_v2_job.scaler.template[0].template[0].vpc_access) == 0 &&
      length(google_cloud_run_v2_job.cleaner.template[0].template[0].vpc_access) == 0
    )
    error_message = "Without an egress policy the jobs need no subnet or NAT and use no VPC egress."
  }
}

run "saas" {
  command = plan

  variables {
    is_saas                       = true
    public_uri_domain             = "upwind.dev"
    upwind_infra_region           = "eu"
    cleaner_service_account_email = "upwind-scaler-abcde@proj-a.iam.gserviceaccount.com"
  }

  assert {
    condition     = { for e in google_cloud_run_v2_job.cleaner.template[0].template[0].containers[0].env : e.name => e.value if e.value != null }["CUSTOMER_CREDENTIALS"] == "wif"
    error_message = "The SaaS cleaner must reach customer projects through WIF."
  }

  assert {
    condition     = { for e in google_cloud_run_v2_job.cleaner.template[0].template[0].containers[0].env : e.name => e.value if e.value != null }["UPWIND_REGION"] == "dev-eu"
    error_message = "A dev deploy must give the cleaner the dev region name."
  }

  assert {
    condition = (
      toset(keys(google_cloud_run_v2_job_iam_member.invoker)) == toset(["scaler", "cleaner"]) &&
      toset(keys(google_secret_manager_secret_iam_member.accessor)) == toset(["upwind-scanner-client-id-abcde", "upwind-scanner-client-secret-abcde"]) &&
      alltrue([for m in concat(values(google_cloud_run_v2_job_iam_member.invoker), values(google_secret_manager_secret_iam_member.accessor)) :
        m.member == "serviceAccount:upwind-scaler-abcde@proj-a.iam.gserviceaccount.com"
      ])
    )
    error_message = "The SaaS hub account must be granted run.invoker on both jobs and access to both secrets."
  }
}

run "private_ranges_only" {
  command = plan

  variables {
    vpc_egress = "PRIVATE_RANGES_ONLY"
  }

  assert {
    condition     = google_compute_subnetwork.jobs[0].ip_cidr_range == "10.255.0.0/26" && google_compute_subnetwork.jobs[0].network == "projects/proj-a/global/networks/upwind-abcde"
    error_message = "The jobs must share one /26 in the project network."
  }

  assert {
    condition     = length(google_compute_router_nat.jobs) == 0
    error_message = "Private-ranges egress reaches Google APIs directly and needs no NAT."
  }

  assert {
    condition = alltrue([for j in [google_cloud_run_v2_job.scaler, google_cloud_run_v2_job.cleaner] :
      j.template[0].template[0].vpc_access[0].egress == "PRIVATE_RANGES_ONLY" &&
      j.template[0].template[0].vpc_access[0].network_interfaces[0].network == "projects/proj-a/global/networks/upwind-abcde"
    ])
    error_message = "Both jobs must use private-ranges egress into the project network."
  }
}

run "all_traffic" {
  command = plan

  variables {
    vpc_egress = "ALL_TRAFFIC"
  }

  assert {
    condition     = length(google_compute_router.jobs) == 1 && google_compute_router_nat.jobs[0].region == google_compute_subnetwork.jobs[0].region
    error_message = "All-traffic egress needs a router and NAT for the jobs' subnet."
  }

  assert {
    condition     = google_cloud_run_v2_job.scaler.template[0].template[0].vpc_access[0].egress == "ALL_TRAFFIC" && google_cloud_run_v2_job.cleaner.template[0].template[0].vpc_access[0].egress == "ALL_TRAFFIC"
    error_message = "Both jobs must use all-traffic egress."
  }
}

run "custom_vpc" {
  command = plan

  override_data {
    target = data.google_project.jobs[0]
    values = { number = "123" }
  }

  variables {
    network    = ""
    vpc_egress = "ALL_TRAFFIC"
    custom_vpc = {
      network    = "projects/host/global/networks/customer"
      subnetwork = "projects/host/regions/us-central1/subnetworks/customer"
    }
  }

  assert {
    condition     = length(google_compute_subnetwork.jobs) == 0 && length(google_compute_router_nat.jobs) == 0
    error_message = "On the customer's network nothing may be added to it."
  }

  assert {
    condition     = google_cloud_run_v2_job.cleaner.template[0].template[0].vpc_access[0].network_interfaces[0].subnetwork == "projects/host/regions/us-central1/subnetworks/customer"
    error_message = "The jobs must attach to the customer's subnet."
  }

  assert {
    condition = (
      google_compute_subnetwork_iam_member.cloud_run_network_user[0].project == "host" &&
      google_compute_subnetwork_iam_member.cloud_run_network_user[0].subnetwork == "customer" &&
      google_compute_subnetwork_iam_member.cloud_run_network_user[0].member == "serviceAccount:service-123@serverless-robot-prod.iam.gserviceaccount.com"
    )
    error_message = "A subnet in another project must grant this project's Cloud Run agent networkUser on it."
  }
}

run "egress_without_network_refused" {
  command = plan

  variables {
    network    = ""
    vpc_egress = "PRIVATE_RANGES_ONLY"
  }

  expect_failures = [var.network]
}

run "saas_cleaner_on_another_account_refused" {
  command = plan

  variables {
    is_saas = true
  }

  expect_failures = [var.cleaner_service_account_email]
}
