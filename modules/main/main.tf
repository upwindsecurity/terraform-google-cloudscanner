locals {
  dev_scaler_image  = "us-east1-docker.pkg.dev/upwindsecurity/images-dev/cloudscanner/scaler:latest"
  prod_scaler_image = "us-east1-docker.pkg.dev/upwindsecurity/images/cloudscanner/scaler:latest"
  project           = var.is_saas ? var.saas_project : var.upwind_orchestrator_project
  network_project   = var.network_project != "" ? var.network_project : local.project
  # A subnet shared from another project needs networkUser granted to this project's agents.
  grant_subnet_network_user = var.custom_network != "" && var.custom_subnet != "" && local.network_project != local.project
  # Sanitize the org_id to be used in resource names
  # SA names can't have underscores and have a small limit on length...
  # Additionally they have to end with a lowercase letter or number......
  org_id_sanitized = replace(lower(var.upwind_organization_id), "org_", "")
  org_id_truncated = substr(local.org_id_sanitized, max(0, length(local.org_id_sanitized) - 5), 5)
  # Get the optional resource suffix
  # Split the email at "@" and take the first part
  username_part = split("@", var.cloudscanner_sa_email)[0]
  # Split the username by "-" character
  parts = split("-", local.username_part)
  # Check if there are at least 4 parts (meaning we have the optional suffix)
  has_suffix = length(local.parts) >= 4
  # Extract the last part before the @ if it exists, otherwise empty string
  custom_suffix          = local.has_suffix ? local.parts[length(local.parts) - 1] : ""
  resource_suffix_hyphen = format("%s%s", local.org_id_truncated, local.custom_suffix == "" ? "" : "-${local.custom_suffix}")

  # The main service account for the Cloud Scanner
  cloudscanner_sa = data.google_service_account.cloudscanner_sa
  # The service account for the Cloud Scanner scaler function
  cloudscanner_scaler_sa = data.google_service_account.cloudscanner_scaler_sa
  # The network for the Cloud Scanner
  network = local.own_network ? google_compute_network.cloudscanner_network[0].self_link : local.network_data.self_link
  subnet = (
    local.own_network ? google_compute_subnetwork.cloudscanner_subnetwork[0].self_link :
    local.use_project_network ? google_compute_subnetwork.scanner[0].self_link :
    local.subnet_data != null ? local.subnet_data.self_link : ""
  )

  # Cloud Run v2's vpc_access.network_interfaces wants the Cloud Run Admin API's
  # short resource path (projects/*/global/networks/*, .../subnetworks/*), not the
  # Compute API self_link that local.network/local.subnet hold - self_link gets
  # rejected with "Expected a network name like projects/*/global/networks/*".
  # The .id attribute on both the resources and the data sources is already in that exact format.
  run_network = local.own_network ? google_compute_network.cloudscanner_network[0].id : local.network_data.id
  run_subnetwork = (
    local.own_network ? google_compute_subnetwork.cloudscanner_subnetwork[0].id :
    local.use_project_network ? google_compute_subnetwork.scanner[0].id :
    local.subnet_data != null ? local.subnet_data.id : null
  )
  # Merge default labels with user-provided labels
  # User labels override defaults if keys conflict
  merged_labels = merge(var.default_labels, var.labels)

  # Prefixes must start with "upwind-tpl-" (the scaler's IAM binding is conditioned on it)
  # and stay within inst_template_max_name_prefix chars, or the google provider falls back to
  # a date-based unique suffix that collides with create_before_destroy replacements (409).
  inst_template_name_prefix      = "upwind-tpl-${var.scanner_id}-"
  dspm_inst_template_name_prefix = "upwind-tpl-ds-${var.scanner_id}-"
}

provider "google" {
  project        = local.project
  access_token   = var.access_token
  default_labels = local.merged_labels
}

resource "null_resource" "always_run" {
  # A scanner moving onto the project network may not have worker_subnet in state yet, and a resource
  # being created does not fire replace_triggered_by. Adding network here changes this resource instead,
  # so the instance groups are still recreated on the new subnet.
  triggers = merge(
    { always_run = var.public_uri_domain },
    local.use_project_network ? { network = var.network } : {},
  )
}

# A new instance template only applies to VMs the group creates later: running workers stay on the
# subnet they booted in, and the old subnet cannot be deleted while they use it. The instance groups
# are recreated whenever the subnet changes, so every worker moves to the new subnet in the same apply.
resource "terraform_data" "worker_subnet" {
  input = local.subnet
}

# Create the instances templates. We're using a blue/green deployment approach for the intstance templates that allows the scaler
# to apply changes to the instance templates as need. Instance templates cannot be modified once created, hence the scaler will use
## a blue/green deployment approach replacing and alternating between the templates as necessary.
resource "google_compute_region_instance_template" "cloudscanner_inst_templates" {
  count        = 2
  project      = local.project
  name_prefix  = local.inst_template_name_prefix
  machine_type = var.machine_type
  region       = var.region

  # Label is used for IsNotCloudScannerInstance
  labels = {
    upwind-component = "cloudscanner"
  }

  # add tags for SSH
  tags = var.enable_iap_ssh ? ["ssh-enabled"] : []

  metadata_startup_script = <<-EOF
    #!/bin/bash
    set -e
    set -o pipefail

    # Log file for debugging
    LOGFILE="/var/log/cloudscanner-startup.log"
    mkdir -p /var/log

    # Redirect all output to both log file and serial console
    # Use tee to write to both, and don't fail if serial console is unavailable
    exec > >(tee -a "$LOGFILE" | (cat >> /dev/ttyS0 2>/dev/null || cat))
    exec 2>&1

    echo "=== Starting Cloud Scanner installation for ${var.scanner_id} ==="
    echo "Timestamp: $(date)"
    echo "Log file: $LOGFILE"

    # Retrieve credentials from Secret Manager
    echo "Getting upwind credentials from Secret Manager for ${var.scanner_id}..."
    echo "Secret ID for client_id: ${data.google_secret_manager_secret.scanner_client_id.secret_id}"
    echo "Secret ID for client_secret: ${data.google_secret_manager_secret.scanner_client_secret.secret_id}"
    echo "Project: ${local.project}"

    # Check if gcloud is available
    if ! command -v gcloud &> /dev/null; then
      echo "ERROR: gcloud command not found"
      exit 1
    fi

    # Get client ID with error checking
    echo "Attempting to retrieve UPWIND_CLIENT_ID..."
    if ! CLIENT_ID_OUTPUT=$(timeout 30 gcloud secrets versions access ${var.scanner_secret_version} --secret=${data.google_secret_manager_secret.scanner_client_id.secret_id} --project=${local.project} 2>&1); then
      echo "ERROR: Failed to retrieve UPWIND_CLIENT_ID from Secret Manager"
      echo "Error output: $CLIENT_ID_OUTPUT"
      exit 1
    fi
    UPWIND_CLIENT_ID="$CLIENT_ID_OUTPUT"
    if [ -z "$UPWIND_CLIENT_ID" ]; then
      echo "ERROR: UPWIND_CLIENT_ID is empty after retrieval"
      exit 1
    fi
    export UPWIND_CLIENT_ID
    echo "Successfully retrieved UPWIND_CLIENT_ID (length: $${#UPWIND_CLIENT_ID})"

    # Get client secret with error checking
    echo "Attempting to retrieve UPWIND_CLIENT_SECRET..."
    if ! CLIENT_SECRET_OUTPUT=$(timeout 30 gcloud secrets versions access ${var.scanner_secret_version} --secret=${data.google_secret_manager_secret.scanner_client_secret.secret_id} --project=${local.project} 2>&1); then
      echo "ERROR: Failed to retrieve UPWIND_CLIENT_SECRET from Secret Manager"
      echo "Error output: $CLIENT_SECRET_OUTPUT"
      exit 1
    fi
    UPWIND_CLIENT_SECRET="$CLIENT_SECRET_OUTPUT"
    if [ -z "$UPWIND_CLIENT_SECRET" ]; then
      echo "ERROR: UPWIND_CLIENT_SECRET is empty after retrieval"
      exit 1
    fi
    export UPWIND_CLIENT_SECRET
    echo "Successfully retrieved UPWIND_CLIENT_SECRET (length: $${#UPWIND_CLIENT_SECRET})"

    export UPWIND_INFRA_REGION=${var.upwind_infra_region}
    export GCP_REGION=${var.region}
    export GCP_CLOUDSCANNER_SA_EMAIL=${local.cloudscanner_sa.email}
    export GCP_CLOUDSCANNER_SCALER_SA_EMAIL=${local.cloudscanner_scaler_sa.email}
    export UPWIND_CLOUDSCANNER_ID=${var.scanner_id}
    export UPWIND_IS_SAAS=${var.is_saas ? "1" : ""}
    export GCP_SAAS_ORCHESTRATOR=${var.upwind_orchestrator_project}
    export UPWIND_GCP_SCAN_DISK_TYPE=${var.scan_disk_type}
    export UPWIND_GCP_SIGN_VOLUME_KEY=${var.scan_volume_sign_key}

    # Write credentials to file for systemd service (matching regular ASG behavior)
    echo "Writing credentials to /etc/cloudscanner.env for systemd service..."
    mkdir -p /etc
    cat > /etc/cloudscanner.env <<-ENVEOF
UPWIND_CLIENT_ID=$UPWIND_CLIENT_ID
UPWIND_CLIENT_SECRET=$UPWIND_CLIENT_SECRET
UPWIND_INFRA_REGION=$UPWIND_INFRA_REGION
GCP_REGION=$GCP_REGION
GCP_CLOUDSCANNER_SA_EMAIL=$GCP_CLOUDSCANNER_SA_EMAIL
GCP_CLOUDSCANNER_SCALER_SA_EMAIL=$GCP_CLOUDSCANNER_SCALER_SA_EMAIL
UPWIND_CLOUDSCANNER_ID=$UPWIND_CLOUDSCANNER_ID
GCP_SAAS_ORCHESTRATOR=$GCP_SAAS_ORCHESTRATOR
export UPWIND_GCP_SCAN_DISK_TYPE=$UPWIND_GCP_SCAN_DISK_TYPE
export UPWIND_GCP_SIGN_VOLUME_KEY=$UPWIND_GCP_SIGN_VOLUME_KEY
ENVEOF
    chmod 600 /etc/cloudscanner.env
    echo "Credentials written to /etc/cloudscanner.env"

    echo "Environment variables set:"
    echo "  UPWIND_INFRA_REGION=$UPWIND_INFRA_REGION"
    echo "  GCP_REGION=$GCP_REGION"
    echo "  UPWIND_CLOUDSCANNER_ID=$UPWIND_CLOUDSCANNER_ID"
    echo "  UPWIND_GCP_SCAN_DISK_TYPE=$UPWIND_GCP_SCAN_DISK_TYPE"
    echo "  UPWIND_GCP_SIGN_VOLUME_KEY=$UPWIND_GCP_SIGN_VOLUME_KEY"

    echo "Getting Cloud Scanner install script for ${var.scanner_id} ..."
    if ! curl -f -L https://get.${var.public_uri_domain}/cloudscanner.sh -o cloudscanner.sh; then
      echo "ERROR: Failed to download install script"
      exit 1
    fi

    chmod +x cloudscanner.sh
    echo "Executing Cloud Scanner install for ${var.scanner_id}..."
    if ! UPWIND_IO=${var.public_uri_domain} bash ./cloudscanner.sh; then
      echo "ERROR: Cloud Scanner install failed with exit code $?"
      exit 1
    fi

    echo "Cloud Scanner install finished successfully for ${var.scanner_id}..."
    echo "Verifying systemd service exists..."
    if systemctl list-units --all --type service --no-legend | grep -qF "upwind-cloudscanner"; then
      echo "SUCCESS: upwind-cloudscanner service found"
      systemctl status upwind-cloudscanner --no-pager || true
      echo "Service status check complete"
    else
      echo "WARNING: upwind-cloudscanner service not found"
      echo "Checking for service file..."
      if [ -f /etc/systemd/system/upwind-cloudscanner.service ]; then
        echo "Service file exists but service not loaded. Attempting daemon-reload..."
        systemctl daemon-reload || true
        systemctl list-units --all --type service --no-legend | grep -i cloudscanner || echo "Still not found after reload"
      else
        echo "Service file does not exist at /etc/systemd/system/upwind-cloudscanner.service"
      fi
    fi
    echo "=== Installation complete ==="
    echo "Startup log saved to: $LOGFILE"
  EOF

  metadata = {
    block-project-ssh-keys = "TRUE"
    enable-oslogin         = "TRUE"
  }

  scheduling {
    preemptible                 = !var.worker_on_demand
    automatic_restart           = var.worker_on_demand
    on_host_maintenance         = var.worker_on_demand ? "MIGRATE" : "TERMINATE"
    provisioning_model          = var.worker_on_demand ? "STANDARD" : "SPOT"
    instance_termination_action = var.worker_on_demand ? null : "STOP"
  }

  # Boot disk
  disk {
    source_image = var.boot_image
    disk_size_gb = var.boot_disk_size_gb
    disk_type    = var.boot_disk_type
    auto_delete  = true
    boot         = true
  }

  # Shielded VM settings. Required to satisfy the
  # constraints/compute.requireShieldedVm org policy (and stricter
  # policies that mandate Secure Boot). The boot image must be
  # UEFI_COMPATIBLE, which the default Ubuntu LTS image is.
  shielded_instance_config {
    enable_secure_boot          = var.enable_secure_boot
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  network_interface {
    network    = local.network
    subnetwork = local.subnet
  }

  service_account {
    email  = local.cloudscanner_sa.email
    scopes = ["cloud-platform"] # Use this scope to defer auth to IAM SA roles
  }

  lifecycle {
    replace_triggered_by  = [null_resource.always_run]
    create_before_destroy = true
  }
}

# Instance Group Manager
resource "google_compute_region_instance_group_manager" "cloudscanner" {
  project                          = local.project
  name                             = "upwind-cs-asg-${var.scanner_id}"
  base_instance_name               = "upwind-vm-${var.scanner_id}"
  region                           = var.region
  distribution_policy_zones        = var.availability_zones
  distribution_policy_target_shape = "BALANCED"

  update_policy {
    type                         = "OPPORTUNISTIC"
    minimal_action               = "NONE"
    max_unavailable_fixed        = length(var.availability_zones) # must be at least the number of zones
    instance_redistribution_type = "NONE"
  }

  instance_lifecycle_policy {
    default_action_on_failure = "DO_NOTHING"
  }

  version {
    name              = "cloudscanner"
    instance_template = google_compute_region_instance_template.cloudscanner_inst_templates[0].id
  }

  all_instances_config {
    labels = merge(local.merged_labels, {
      upwind_component = "cloudscanner"
      name             = "upwind-cs-asg-${var.scanner_id}"
    })
  }

  # Setting the initial target size. The number of VMs to be created when the instance group is created.
  target_size = var.target_size

  lifecycle {
    replace_triggered_by = [null_resource.always_run, terraform_data.worker_subnet]
    # The scaler adjusts target_size at runtime; don't fight it on subsequent applies.
    ignore_changes = [target_size]
  }

  # Workers download the installer at boot, so the NAT must exist before they start.
  depends_on = [google_compute_subnetwork_iam_member.cloudscanner_network_user, google_compute_router_nat.scanner, google_compute_router_nat.cloudscanner_router_nat]
}

# DSPM Instance Templates
# Create DSPM instance templates for Data Security Posture Management scanning
# Similar to regular templates but using install_dspm instead of regular install
resource "google_compute_region_instance_template" "cloudscanner_dspm_inst_templates" {
  count        = var.dspm_enabled ? 2 : 0
  project      = local.project
  name_prefix  = local.dspm_inst_template_name_prefix
  machine_type = var.dspm_machine_type
  region       = var.region

  # Label is used for IsNotCloudScannerInstance
  labels = {
    upwind-component = "cloudscanner-dspm"
  }

  # add tags for SSH
  tags = var.enable_iap_ssh ? ["ssh-enabled"] : []

  metadata_startup_script = <<-EOF
    #!/bin/bash
    set -e
    set -o pipefail

    # Log file for debugging
    LOGFILE="/var/log/cloudscanner-startup.log"
    mkdir -p /var/log

    # Redirect all output to both log file and serial console
    # Use tee to write to both, and don't fail if serial console is unavailable
    exec > >(tee -a "$LOGFILE" | (cat >> /dev/ttyS0 2>/dev/null || cat))
    exec 2>&1

    echo "=== Starting DSPM Cloud Scanner installation for ${var.scanner_id} ==="
    echo "Timestamp: $(date)"
    echo "Log file: $LOGFILE"

    # Retrieve credentials from Secret Manager
    echo "Getting upwind credentials from Secret Manager for ${var.scanner_id}..."
    echo "Secret ID for client_id: ${data.google_secret_manager_secret.scanner_client_id.secret_id}"
    echo "Secret ID for client_secret: ${data.google_secret_manager_secret.scanner_client_secret.secret_id}"
    echo "Project: ${local.project}"

    # Check if gcloud is available
    if ! command -v gcloud &> /dev/null; then
      echo "ERROR: gcloud command not found"
      exit 1
    fi

    # Configure gcloud to use the instance's service account
    echo "Configuring gcloud to use instance service account..."
    gcloud config set account $(curl -s "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/email" -H "Metadata-Flavor: Google") 2>&1 || true
    gcloud config set project ${local.project} 2>&1 || true

    # Verify we can access the metadata server
    echo "Verifying service account access..."
    SA_EMAIL=$(curl -s "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/email" -H "Metadata-Flavor: Google" 2>&1)
    echo "Service account: $SA_EMAIL"

    # Get client ID with error checking
    echo "Attempting to retrieve UPWIND_CLIENT_ID..."
    if ! CLIENT_ID_OUTPUT=$(timeout 30 gcloud secrets versions access ${var.scanner_secret_version} --secret=${data.google_secret_manager_secret.scanner_client_id.secret_id} --project=${local.project} 2>&1); then
      echo "ERROR: Failed to retrieve UPWIND_CLIENT_ID from Secret Manager"
      echo "Error output: $CLIENT_ID_OUTPUT"
      exit 1
    fi
    UPWIND_CLIENT_ID="$CLIENT_ID_OUTPUT"
    if [ -z "$UPWIND_CLIENT_ID" ]; then
      echo "ERROR: UPWIND_CLIENT_ID is empty after retrieval"
      exit 1
    fi
    export UPWIND_CLIENT_ID
    echo "Successfully retrieved UPWIND_CLIENT_ID (length: $${#UPWIND_CLIENT_ID})"

    # Get client secret with error checking
    echo "Attempting to retrieve UPWIND_CLIENT_SECRET..."
    if ! CLIENT_SECRET_OUTPUT=$(timeout 30 gcloud secrets versions access ${var.scanner_secret_version} --secret=${data.google_secret_manager_secret.scanner_client_secret.secret_id} --project=${local.project} 2>&1); then
      echo "ERROR: Failed to retrieve UPWIND_CLIENT_SECRET from Secret Manager"
      echo "Error output: $CLIENT_SECRET_OUTPUT"
      exit 1
    fi
    UPWIND_CLIENT_SECRET="$CLIENT_SECRET_OUTPUT"
    if [ -z "$UPWIND_CLIENT_SECRET" ]; then
      echo "ERROR: UPWIND_CLIENT_SECRET is empty after retrieval"
      exit 1
    fi
    export UPWIND_CLIENT_SECRET
    echo "Successfully retrieved UPWIND_CLIENT_SECRET (length: $${#UPWIND_CLIENT_SECRET})"

    export UPWIND_INFRA_REGION=${var.upwind_infra_region}
    export GCP_REGION=${var.region}
    export GCP_CLOUDSCANNER_SA_EMAIL=${local.cloudscanner_sa.email}
    export GCP_CLOUDSCANNER_SCALER_SA_EMAIL=${local.cloudscanner_scaler_sa.email}
    export UPWIND_CLOUDSCANNER_ID=${var.scanner_id}
    export UPWIND_IS_SAAS=${var.is_saas ? "1" : ""}
    export GCP_SAAS_ORCHESTRATOR=${var.upwind_orchestrator_project}

    # Write credentials to file for systemd service (matching regular ASG behavior)
    echo "Writing credentials to /etc/cloudscanner.env for systemd service..."
    mkdir -p /etc
    cat > /etc/cloudscanner.env <<-ENVEOF
UPWIND_CLIENT_ID=$UPWIND_CLIENT_ID
UPWIND_CLIENT_SECRET=$UPWIND_CLIENT_SECRET
UPWIND_INFRA_REGION=$UPWIND_INFRA_REGION
GCP_REGION=$GCP_REGION
GCP_CLOUDSCANNER_SA_EMAIL=$GCP_CLOUDSCANNER_SA_EMAIL
GCP_CLOUDSCANNER_SCALER_SA_EMAIL=$GCP_CLOUDSCANNER_SCALER_SA_EMAIL
UPWIND_CLOUDSCANNER_ID=$UPWIND_CLOUDSCANNER_ID
GCP_SAAS_ORCHESTRATOR=$GCP_SAAS_ORCHESTRATOR
ENVEOF
    chmod 600 /etc/cloudscanner.env
    echo "Credentials written to /etc/cloudscanner.env"

    echo "Environment variables set:"
    echo "  UPWIND_INFRA_REGION=$UPWIND_INFRA_REGION"
    echo "  GCP_REGION=$GCP_REGION"
    echo "  UPWIND_CLOUDSCANNER_ID=$UPWIND_CLOUDSCANNER_ID"

    echo "Getting Cloud Scanner install script for ${var.scanner_id} ..."
    if ! curl -f -L https://get.${var.public_uri_domain}/cloudscanner.sh -o cloudscanner.sh; then
      echo "ERROR: Failed to download install script"
      exit 1
    fi

    chmod +x cloudscanner.sh
    echo "Executing Cloud Scanner DSPM install for ${var.scanner_id}..."
    if ! UPWIND_IO=${var.public_uri_domain} bash ./cloudscanner.sh install_dspm; then
      echo "ERROR: Cloud Scanner DSPM install failed with exit code $?"
      exit 1
    fi

    echo "Cloud Scanner DSPM install finished successfully for ${var.scanner_id}..."
    echo "Verifying systemd service exists..."
    if systemctl list-units --all --type service --no-legend | grep -qF "upwind-cloudscanner"; then
      echo "SUCCESS: upwind-cloudscanner service found"
      systemctl status upwind-cloudscanner --no-pager || true
      echo "Service status check complete"
    else
      echo "WARNING: upwind-cloudscanner service not found"
      echo "Checking for service file..."
      if [ -f /etc/systemd/system/upwind-cloudscanner.service ]; then
        echo "Service file exists but service not loaded. Attempting daemon-reload..."
        systemctl daemon-reload || true
        systemctl list-units --all --type service --no-legend | grep -i cloudscanner || echo "Still not found after reload"
      else
        echo "Service file does not exist at /etc/systemd/system/upwind-cloudscanner.service"
      fi
    fi
    echo "=== Installation complete ==="
    echo "Startup log saved to: $LOGFILE"
  EOF

  metadata = {
    block-project-ssh-keys = "TRUE"
    enable-oslogin         = "TRUE"
  }

  scheduling {
    preemptible                 = !var.dspm_worker_on_demand
    automatic_restart           = var.dspm_worker_on_demand
    on_host_maintenance         = var.dspm_worker_on_demand ? "MIGRATE" : "TERMINATE"
    provisioning_model          = var.dspm_worker_on_demand ? "STANDARD" : "SPOT"
    instance_termination_action = var.dspm_worker_on_demand ? null : "STOP"
  }

  # Boot disk
  disk {
    source_image = var.boot_image
    disk_size_gb = var.boot_disk_size_gb
    disk_type    = var.boot_disk_type
    auto_delete  = true
    boot         = true
  }

  # Shielded VM settings. Required to satisfy the
  # constraints/compute.requireShieldedVm org policy (and stricter
  # policies that mandate Secure Boot). The boot image must be
  # UEFI_COMPATIBLE, which the default Ubuntu LTS image is.
  shielded_instance_config {
    enable_secure_boot          = var.enable_secure_boot
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  network_interface {
    network    = local.network
    subnetwork = local.subnet
  }

  service_account {
    email  = local.cloudscanner_sa.email
    scopes = ["cloud-platform"] # Use this scope to defer auth to IAM SA roles
  }

  lifecycle {
    replace_triggered_by  = [null_resource.always_run]
    create_before_destroy = true
  }
}

# DSPM Instance Group Manager
resource "google_compute_region_instance_group_manager" "cloudscanner_dspm" {
  count                            = var.dspm_enabled ? 1 : 0
  project                          = local.project
  name                             = "upwind-cs-asg-dspm-${var.scanner_id}"
  base_instance_name               = "upwind-vm-dspm-${var.scanner_id}"
  region                           = var.region
  distribution_policy_zones        = var.availability_zones
  distribution_policy_target_shape = "BALANCED"

  update_policy {
    type                         = "OPPORTUNISTIC"
    minimal_action               = "NONE"
    max_unavailable_fixed        = length(var.availability_zones) # must be at least the number of zones
    instance_redistribution_type = "NONE"
  }

  instance_lifecycle_policy {
    default_action_on_failure = "DO_NOTHING"
  }

  version {
    name              = "cloudscanner-dspm"
    instance_template = google_compute_region_instance_template.cloudscanner_dspm_inst_templates[0].id
  }

  all_instances_config {
    labels = merge(local.merged_labels, {
      upwind_component = "cloudscanner-dspm"
      name             = "upwind-cs-asg-dspm-${var.scanner_id}"
    })
  }

  # Setting the initial target size. The number of VMs to be created when the instance group is created.
  target_size = 1

  lifecycle {
    replace_triggered_by = [null_resource.always_run, terraform_data.worker_subnet]
    # The scaler adjusts target_size at runtime; don't fight it on subsequent applies.
    ignore_changes = [target_size]
  }

  # Workers download the installer at boot, so the NAT must exist before they start.
  depends_on = [google_compute_subnetwork_iam_member.cloudscanner_network_user, google_compute_router_nat.scanner, google_compute_router_nat.cloudscanner_router_nat]
}

# Scaler Function
resource "google_cloud_run_v2_job" "scaler_function" {
  count = var.create_scaler ? 1 : 0

  project             = local.project
  name                = "upwind-scaler-function-${var.scanner_id}"
  location            = var.region
  deletion_protection = false

  # Unset by default. Only needed to satisfy the constraints/run.allowedBinaryAuthorizationPolicies
  # org policy, which rejects Cloud Run resources that declare no Binary Authorization policy.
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
        image = (var.public_uri_domain == "upwind.io") ? local.prod_scaler_image : local.dev_scaler_image

        # Explicitly setting resource limits to the lowest values possible
        resources {
          limits = {
            memory = "512Mi"
            cpu    = "1"
          }
        }

        env {
          name  = "GCP_PROJECT_ID"
          value = local.project
        }

        env {
          name  = "GCP_MIG_REGION"
          value = google_compute_region_instance_group_manager.cloudscanner.region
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
          name  = "UPWIND_CONFIG_ID"
          value = var.scanner_id
        }

        env {
          name  = "UPWIND_ONBOARDING_VERSION"
          value = "1"
        }

        env {
          name = "UPWIND_AUTH_CLIENT_ID"
          value_source {
            secret_key_ref {
              secret = data.google_secret_manager_secret.scanner_client_id.secret_id
              # Defaults to "latest", which is resolved at each job execution, so a
              # rotated credential is picked up automatically without a terraform apply.
              # Pinning a numeric version here would leave the scaler on a stale
              # (possibly disabled) version after rotation, causing ObtainToken 401s.
              version = var.scanner_secret_version
            }
          }
        }

        env {
          name = "UPWIND_AUTH_CLIENT_SECRET"
          value_source {
            secret_key_ref {
              secret  = data.google_secret_manager_secret.scanner_client_secret.secret_id
              version = var.scanner_secret_version
            }
          }
        }
      }

      # Direct VPC egress is off by default: Cloud Run holds its egress addresses in the
      # subnet for 1-2 hours after the job is deleted, which blocks destroying the network,
      # and it slows the job's startup. It is only needed to satisfy the
      # constraints/run.allowedVPCEgress org policy some customers enforce, which rejects
      # Cloud Run resources with no explicit egress setting.
      dynamic "vpc_access" {
        for_each = var.scaler_vpc_egress_enabled ? [1] : []
        content {
          network_interfaces {
            network    = local.run_network
            subnetwork = local.run_subnetwork
          }
          egress = var.scaler_vpc_egress
        }
      }

      # Setting the max tries to 1 as the retries will be performed by the Job scheduler
      max_retries = 1
      # Setting the max time for a task to 5 minutes
      timeout = "300s"

      service_account = local.cloudscanner_scaler_sa.email
    }

    # Set concurrency so that only one instance runs at a time
    parallelism = 1
    task_count  = 1
  }

  depends_on = [google_compute_subnetwork_iam_member.scaler_network_user]
}

# Scheduler for running the scaler function
# Deployed in the scanner's region when Cloud Scheduler supports it (see local.scheduler_region), so an org
# policy that allows the scanner also allows its Scheduler job.
# Each scheduler job can have a single HTTP target, so we create a separate job for each scanner.
resource "google_cloud_scheduler_job" "scaler_scheduler_job" {
  count = var.create_scaler ? 1 : 0

  project  = local.project
  name     = "upwind-scaler-scheduler-job-${var.scanner_id}"
  region   = local.scheduler_region
  schedule = var.scaler_function_schedule


  http_target {
    http_method = "POST"
    uri         = "https://run.googleapis.com/v2/projects/${local.project}/locations/${google_cloud_run_v2_job.scaler_function[0].location}/jobs/${google_cloud_run_v2_job.scaler_function[0].name}:run"

    oauth_token {
      service_account_email = local.cloudscanner_scaler_sa.email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }

  depends_on = [google_cloud_run_v2_job.scaler_function]
}

# Keep existing scaler jobs in place now that they are optional.
moved {
  from = google_cloud_run_v2_job.scaler_function
  to   = google_cloud_run_v2_job.scaler_function[0]
}

moved {
  from = google_cloud_scheduler_job.scaler_scheduler_job
  to   = google_cloud_scheduler_job.scaler_scheduler_job[0]
}
