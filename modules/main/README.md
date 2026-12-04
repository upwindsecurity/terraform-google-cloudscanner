# Upwind Cloud Scanner Module for Google Cloud

This Terraform module deploys the Upwind Cloud Scanner infrastructure on Google Cloud. The Cloud Scanner
provides comprehensive security scanning and monitoring capabilities for your Google Cloud resources.

The module creates:

- Auto-scaling compute instances for Cloud Scanner workloads
- Cloud Run job for automatic scaling management
- Cloud Scheduler for periodic scaling operations
- VPC network infrastructure (optional)
- IAM roles and service account bindings
- Secret Manager integration for credentials

To scale every scanner in a project from one job instead, apply [modules/jobs](../jobs/) once for the project and set `create_scaler = false` here. To share one network between a project's scanners, apply [modules/network](../network/) once for the project and pass its name as `network` here.

## Authentication and permissions

Leave `access_token` unset to use the provider's ambient credentials: `gcloud auth application-default login`,
a CI workload identity, or `GOOGLE_APPLICATION_CREDENTIALS`. Set it only to deploy with a short-lived token.

The deploying identity needs, in the project the scanner runs in:

- The permissions of the `CloudScannerDeploymentRole` the Upwind onboarding module creates (compute, networking,
  Cloud Run, Cloud Scheduler, `iam.serviceAccounts.get` and `iam.serviceAccounts.actAs` on the scanner service accounts)
- `secretmanager.secrets.get` on the `upwind-scanner-client-id-*` and `upwind-scanner-client-secret-*` secrets, to
  look them up by name
- With a subnet shared from another project, `resourcemanager.projects.get` on the scanner project, and
  `compute.subnetworks.getIamPolicy` and `compute.subnetworks.setIamPolicy` on that subnet

The deploying identity never reads the scanner credentials, so it needs no `secretmanager.versions.access`. The
scanner instances read them from Secret Manager at boot, as the scanner service account.

## Moving a scanner onto the project network

A scanner on the project network is scaled by [modules/jobs](../jobs/), so it needs `create_scaler = false`. If the
scanner's own scaler used Direct VPC egress (`scaler_vpc_egress_enabled = true`), Cloud Run holds its addresses in the
scanner's old subnet for 1-2 hours after the scaler is deleted, and the old subnet cannot be deleted until then. Move it
in three applies:

1. Apply [modules/network](../network/) and [modules/jobs](../jobs/) for the project. The project's scaler now scales
   this scanner too.
2. Apply this module with `create_scaler = false`, which deletes the scanner's own scaler.
3. After about two hours, apply it with `network` set. The workers move to their new subnet and the old network is
   deleted.

Without Direct VPC egress on the old scaler, steps 2 and 3 can be one apply. Until step 3 the workers stay on the old
subnet and keep scanning. Step 3 deletes the instance groups before recreating them on the new subnet, so it stops the
workers briefly and cancels any scans in flight: apply it when a short gap in scanning is acceptable.

<!-- BEGIN_TF_DOCS -->

## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_google"></a> [google](#requirement\_google) | >= 6.23.0, < 8.0.0 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_google"></a> [google](#provider\_google) | >= 6.23.0, < 8.0.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.0.0 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [google_cloud_run_v2_job.scaler_function](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_job) | resource |
| [google_cloud_scheduler_job.scaler_scheduler_job](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_scheduler_job) | resource |
| [google_compute_firewall.cloudscanner_fw_iap_ssh](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_firewall) | resource |
| [google_compute_network.cloudscanner_network](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_network) | resource |
| [google_compute_region_instance_group_manager.cloudscanner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_region_instance_group_manager) | resource |
| [google_compute_region_instance_group_manager.cloudscanner_dspm](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_region_instance_group_manager) | resource |
| [google_compute_region_instance_template.cloudscanner_dspm_inst_templates](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_region_instance_template) | resource |
| [google_compute_region_instance_template.cloudscanner_inst_templates](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_region_instance_template) | resource |
| [google_compute_router.cloudscanner_router](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router) | resource |
| [google_compute_router.scanner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router) | resource |
| [google_compute_router_nat.cloudscanner_router_nat](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router_nat) | resource |
| [google_compute_router_nat.scanner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router_nat) | resource |
| [google_compute_subnetwork.cloudscanner_subnetwork](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork) | resource |
| [google_compute_subnetwork.scanner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork) | resource |
| [google_compute_subnetwork_iam_member.cloudscanner_network_user](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork_iam_member) | resource |
| [google_compute_subnetwork_iam_member.scaler_network_user](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork_iam_member) | resource |
| [null_resource.always_run](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
| [terraform_data.worker_subnet](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [google_compute_network.custom_network](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/compute_network) | data source |
| [google_compute_network.project_network](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/compute_network) | data source |
| [google_compute_subnetwork.custom_subnet](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/compute_subnetwork) | data source |
| [google_compute_subnetwork.taken](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/compute_subnetwork) | data source |
| [google_project.scanner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/project) | data source |
| [google_secret_manager_secret.scanner_client_id](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/secret_manager_secret) | data source |
| [google_secret_manager_secret.scanner_client_secret](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/secret_manager_secret) | data source |
| [google_service_account.cloudscanner_sa](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/service_account) | data source |
| [google_service_account.cloudscanner_scaler_sa](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/service_account) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_access_token"></a> [access\_token](#input\_access\_token) | An OAuth access token to authenticate with Google Cloud. Leave unset to use the provider's ambient credentials (Application Default Credentials, e.g. from `gcloud auth application-default login` or a CI workload identity). | `string` | `null` | no |
| <a name="input_availability_zones"></a> [availability\_zones](#input\_availability\_zones) | The zones within the region that will be used for zone based resources. | `list(any)` | <pre>[<br/>  "us-central1-a",<br/>  "us-central1-b",<br/>  "us-central1-c"<br/>]</pre> | no |
| <a name="input_binary_authorization_policy"></a> [binary\_authorization\_policy](#input\_binary\_authorization\_policy) | Binary Authorization policy for the scaler Cloud Run job. Only needed where a GCP org policy (constraints/run.allowedBinaryAuthorizationPolicies) requires Cloud Run resources to declare one. Empty leaves it unset; "default" uses the project's default Binary Authorization policy; otherwise the full name of a Cloud Run platform policy (projects/<project>/platforms/cloudRun/policies/<policy>). The scaler image must then be allowed by that policy. | `string` | `""` | no |
| <a name="input_boot_disk_size_gb"></a> [boot\_disk\_size\_gb](#input\_boot\_disk\_size\_gb) | The disk size in GB to use. | `number` | `40` | no |
| <a name="input_boot_disk_type"></a> [boot\_disk\_type](#input\_boot\_disk\_type) | The disk type to use. | `string` | `"pd-standard"` | no |
| <a name="input_boot_image"></a> [boot\_image](#input\_boot\_image) | The source image to use for instances. | `string` | `"ubuntu-os-cloud/ubuntu-2604-lts-amd64"` | no |
| <a name="input_cloudscanner_sa_email"></a> [cloudscanner\_sa\_email](#input\_cloudscanner\_sa\_email) | The cloudscanner service account email to use. | `string` | n/a | yes |
| <a name="input_cloudscanner_scaler_sa_email"></a> [cloudscanner\_scaler\_sa\_email](#input\_cloudscanner\_scaler\_sa\_email) | The cloudscanner scaler service account email to use. | `string` | n/a | yes |
| <a name="input_create_scaler"></a> [create\_scaler](#input\_create\_scaler) | Create this scanner's own scaler Cloud Run job and Scheduler job. Set to false when the project's scanners are scaled by modules/jobs instead: applying with false removes this scanner's scaler. | `bool` | `true` | no |
| <a name="input_custom_network"></a> [custom\_network](#input\_custom\_network) | The name of a custom network to use. | `string` | `""` | no |
| <a name="input_custom_subnet"></a> [custom\_subnet](#input\_custom\_subnet) | The name of a custom subnetwork to use. | `string` | `""` | no |
| <a name="input_default_labels"></a> [default\_labels](#input\_default\_labels) | Default labels applied to all resources (can be overridden) | `map(string)` | <pre>{<br/>  "component": "upwind",<br/>  "managed_by": "terraform"<br/>}</pre> | no |
| <a name="input_default_scheduler_region"></a> [default\_scheduler\_region](#input\_default\_scheduler\_region) | The default region to use for the Cloud Scheduler job if no specific region is provided. | `string` | `"us-central1"` | no |
| <a name="input_dspm_enabled"></a> [dspm\_enabled](#input\_dspm\_enabled) | Enable DSPM (Data Security Posture Management). If false, DSPM MIG will not be created. | `bool` | `false` | no |
| <a name="input_dspm_machine_type"></a> [dspm\_machine\_type](#input\_dspm\_machine\_type) | The machine type to use for DSPM workers. | `string` | `"e2-highmem-2"` | no |
| <a name="input_dspm_worker_on_demand"></a> [dspm\_worker\_on\_demand](#input\_dspm\_worker\_on\_demand) | Run DSPM workers on standard (on-demand) VMs instead of Spot. | `bool` | `false` | no |
| <a name="input_enable_iap_ssh"></a> [enable\_iap\_ssh](#input\_enable\_iap\_ssh) | Whether to enable SSH access via IAP | `bool` | `true` | no |
| <a name="input_enable_secure_boot"></a> [enable\_secure\_boot](#input\_enable\_secure\_boot) | Enable Secure Boot on scanner instances. Requires a UEFI\_COMPATIBLE, signed boot image (the default Ubuntu LTS image qualifies). vTPM and integrity monitoring are always enabled. | `bool` | `true` | no |
| <a name="input_is_saas"></a> [is\_saas](#input\_is\_saas) | Deploy the scanner into the Upwind SaaS project (saas\_project) instead of the customer's orchestrator project. | `bool` | `false` | no |
| <a name="input_labels"></a> [labels](#input\_labels) | A map of labels to apply to all resources | `map(string)` | `{}` | no |
| <a name="input_machine_type"></a> [machine\_type](#input\_machine\_type) | The machine type to use for scanner workers. | `string` | `"e2-highmem-2"` | no |
| <a name="input_min_nat_ports_per_vm"></a> [min\_nat\_ports\_per\_vm](#input\_min\_nat\_ports\_per\_vm) | Minimum number of ports allocated to each VM for NAT service | `number` | `64` | no |
| <a name="input_network"></a> [network](#input\_network) | Name of the project network created by modules/network, in the scanner's project. The scanner adds its own subnet, router and NAT to it, in a free /20 of its region's reserved range, and must be scaled by modules/jobs (create\_scaler = false). Empty creates a network for this scanner alone. | `string` | `""` | no |
| <a name="input_network_project"></a> [network\_project](#input\_network\_project) | The project that holds custom\_network and custom\_subnet, such as a Shared VPC host project. Defaults to the project the scanner is deployed in. When it differs, the scanner project's service agents are granted roles/compute.networkUser on custom\_subnet. | `string` | `""` | no |
| <a name="input_public_uri_domain"></a> [public\_uri\_domain](#input\_public\_uri\_domain) | The public URI domain. | `string` | `"upwind.io"` | no |
| <a name="input_region"></a> [region](#input\_region) | The region that all resources will be created in. | `string` | `"us-central1"` | no |
| <a name="input_saas_project"></a> [saas\_project](#input\_saas\_project) | The Upwind-owned Google Cloud project the scanner is deployed in when is\_saas is true. | `string` | `""` | no |
| <a name="input_scaler_function_schedule"></a> [scaler\_function\_schedule](#input\_scaler\_function\_schedule) | The schedule to use for the scaler function. | `string` | `"*/10 * * * *"` | no |
| <a name="input_scaler_vpc_egress"></a> [scaler\_vpc\_egress](#input\_scaler\_vpc\_egress) | Egress setting for the scaler function's Direct VPC egress, used when scaler\_vpc\_egress\_enabled is true. | `string` | `"ALL_TRAFFIC"` | no |
| <a name="input_scaler_vpc_egress_enabled"></a> [scaler\_vpc\_egress\_enabled](#input\_scaler\_vpc\_egress\_enabled) | Attach the scaler function to the VPC with Direct VPC egress. Only needed where a GCP org policy (constraints/run.allowedVPCEgress) requires Cloud Run resources to declare an egress setting: it delays the scaler's startup and holds addresses in the subnet for hours after the scaler is deleted, blocking network teardown. | `bool` | `false` | no |
| <a name="input_scan_disk_type"></a> [scan\_disk\_type](#input\_scan\_disk\_type) | The disk type scanner workers restore snapshots as. SSD-backed types count against the region's SSD\_TOTAL\_GB quota. | `string` | `"pd-standard"` | no |
| <a name="input_scan_volume_sign_key"></a> [scan\_volume\_sign\_key](#input\_scan\_volume\_sign\_key) | The KMS cryptoKey the worker signs each SaaS scan volume's provenance claim with, so the volume-vetter can verify it (projects/P/locations/L/keyRings/R/cryptoKeys/K). Empty disables signing (self-hosted scanners, which have no vetter). | `string` | `""` | no |
| <a name="input_scanner_id"></a> [scanner\_id](#input\_scanner\_id) | The Upwind Scanner ID. | `string` | n/a | yes |
| <a name="input_scanner_secret_version"></a> [scanner\_secret\_version](#input\_scanner\_secret\_version) | Secret Manager version for the scanner client id/secret mounted into the scaler job. Defaults to "latest", so a rotated credential is picked up on the next job execution with no apply. Set to a specific numeric version (e.g. "3") only to deliberately pin. | `string` | `"latest"` | no |
| <a name="input_scheduler_region"></a> [scheduler\_region](#input\_scheduler\_region) | The region to use for the Cloud Scheduler job. If not set, the scanner's region is used when Cloud Scheduler supports it, else a region on the same continent, else default\_scheduler\_region. | `string` | `""` | no |
| <a name="input_target_size"></a> [target\_size](#input\_target\_size) | The target size of the autoscaling group. | `number` | `1` | no |
| <a name="input_upwind_infra_region"></a> [upwind\_infra\_region](#input\_upwind\_infra\_region) | The Upwind infrastructure region where the resources are created. | `string` | `"us"` | no |
| <a name="input_upwind_orchestrator_project"></a> [upwind\_orchestrator\_project](#input\_upwind\_orchestrator\_project) | The main Google Cloud project where the resources are created. | `string` | n/a | yes |
| <a name="input_upwind_organization_id"></a> [upwind\_organization\_id](#input\_upwind\_organization\_id) | The Upwind Organization ID. | `string` | n/a | yes |
| <a name="input_worker_on_demand"></a> [worker\_on\_demand](#input\_worker\_on\_demand) | Run workers on standard (on-demand) VMs instead of Spot, so long scans are not preempted. | `bool` | `false` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_gcp_asg_name"></a> [gcp\_asg\_name](#output\_gcp\_asg\_name) | The name of the Cloud Scanner Instance Manager Group. |
| <a name="output_gcp_dspm_asg_name"></a> [gcp\_dspm\_asg\_name](#output\_gcp\_dspm\_asg\_name) | The name of the Cloud Scanner DSPM Instance Manager Group. |
<!-- END_TF_DOCS -->
