# Upwind Cloud Scanner Jobs Module for Google Cloud

This Terraform module deploys the scaler and the cleaner for every Cloud Scanner in one project, as one stack: the outpost orchestrator project, or the SaaS project with `is_saas = true`. Apply it once per project, alongside `modules/main` (with `create_scaler = false`) for each region that has a scanner, and after `modules/network` when the jobs attach to the project network.

The module creates:

- Cloud Run job that scales every Cloud Scanner instance group in the project
- Cloud Run job that deletes the scan disks and snapshots scans leave behind
- A Cloud Scheduler job for each
- Subnet, router and NAT in the project network, as the egress policy requires (optional)
- IAM bindings for the scaler service account on the jobs and the scanner secrets (SaaS only)
- `roles/compute.networkUser` for this project's Cloud Run agent on a `custom_vpc` subnet in another project (optional)

The jobs only attach to a network where the project's `constraints/run.allowedVPCEgress` org policy requires it. Set `vpc_egress` to what the policy allows:

| Policy | `vpc_egress` | Network resources created |
|---|---|---|
| Not set, or allows all | `""` | None |
| Allows `private-ranges-only` | `PRIVATE_RANGES_ONLY` | One /26 subnet in the project network |
| Allows only `all-traffic` | `ALL_TRAFFIC` | The subnet, plus a router and NAT |

With `custom_vpc`, the jobs attach to the customer's subnet instead and nothing is added to it: under `ALL_TRAFFIC` the customer's network must route out itself.

Cloud Run holds its egress addresses in the subnet for 1-2 hours after the jobs are deleted, so destroying the subnet fails until then.

## Usage

```hcl
module "cloudscanner_jobs" {
  source = "upwindsecurity/cloudscanner/google//modules/jobs"

  project                       = "my-orchestrator-project"
  region                        = "us-central1"
  name                          = "upwind-jobs-abcde"
  network                       = module.cloudscanner_network.name
  vpc_egress                    = "ALL_TRAFFIC"
  scaler_name                   = "upwind-scaler-abcde"
  scaler_service_account_email  = "upwind-scaler-abcde@my-orchestrator-project.iam.gserviceaccount.com"
  cleaner_name                  = "upwind-cleaner-abcde"
  cleaner_service_account_email = "upwind-cs-abcde@my-orchestrator-project.iam.gserviceaccount.com"
  client_id_secret              = "upwind-scanner-client-id-abcde"
  client_secret_secret          = "upwind-scanner-client-secret-abcde"
  access_token                  = var.access_token
}
```

## Migrating from modules/scaler and modules/cleaner

This module replaces the two separate stacks with one. It uses the same job names, so its jobs cannot be created while the old ones still exist, and `moved` blocks cannot help because each old module kept its own state. Either:

- destroy the old scaler and cleaner stacks, then apply this module, or
- import the existing jobs and Scheduler jobs into this module's state (`google_cloud_run_v2_job.scaler`, `google_cloud_run_v2_job.cleaner`, `google_cloud_scheduler_job.jobs["scaler"]`, `google_cloud_scheduler_job.jobs["cleaner"]`), then remove them from the old stacks' state without destroying them.

A network the old modules created for egress (`scaler_vpc_egress_enabled`, `cleaner_vpc_egress_enabled`) cannot be deleted for 1-2 hours after its job is gone, while Cloud Run still holds its addresses.

<!-- BEGIN_TF_DOCS -->

## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_google"></a> [google](#requirement\_google) | >= 6.23.0, < 8.0.0 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_google"></a> [google](#provider\_google) | >= 6.23.0, < 8.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [google_cloud_run_v2_job.cleaner](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_job) | resource |
| [google_cloud_run_v2_job.scaler](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_job) | resource |
| [google_cloud_run_v2_job_iam_member.invoker](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_run_v2_job_iam_member) | resource |
| [google_cloud_scheduler_job.jobs](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/cloud_scheduler_job) | resource |
| [google_compute_router.jobs](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router) | resource |
| [google_compute_router_nat.jobs](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_router_nat) | resource |
| [google_compute_subnetwork.jobs](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork) | resource |
| [google_compute_subnetwork_iam_member.cloud_run_network_user](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_subnetwork_iam_member) | resource |
| [google_secret_manager_secret_iam_member.accessor](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/secret_manager_secret_iam_member) | resource |
| [google_project.jobs](https://registry.terraform.io/providers/hashicorp/google/latest/docs/data-sources/project) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_access_token"></a> [access\_token](#input\_access\_token) | An OAuth access token to authenticate with Google Cloud. Leave unset to use the provider's ambient credentials (Application Default Credentials, e.g. from `gcloud auth application-default login` or a CI workload identity). | `string` | `null` | no |
| <a name="input_binary_authorization_policy"></a> [binary\_authorization\_policy](#input\_binary\_authorization\_policy) | Binary Authorization policy for both jobs. Only needed where a GCP org policy (constraints/run.allowedBinaryAuthorizationPolicies) requires Cloud Run resources to declare one. Empty leaves it unset; "default" uses the project's default Binary Authorization policy; otherwise the full name of a Cloud Run platform policy (projects/<project>/platforms/cloudRun/policies/<policy>). Both images must then be allowed by that policy. | `string` | `""` | no |
| <a name="input_cleaner_name"></a> [cleaner\_name](#input\_cleaner\_name) | Name of the cleaner Cloud Run job, which deletes the scan disks and snapshots scans leave behind. | `string` | n/a | yes |
| <a name="input_cleaner_service_account_email"></a> [cleaner\_service\_account\_email](#input\_cleaner\_service\_account\_email) | The service account the cleaner runs as: the one that created the scan disks and snapshots. With is\_saas it must be the scaler's account, which holds the secret grant. | `string` | n/a | yes |
| <a name="input_client_id_secret"></a> [client\_id\_secret](#input\_client\_id\_secret) | Secret Manager secret id, in var.project, holding the scanner client id. | `string` | n/a | yes |
| <a name="input_client_secret_secret"></a> [client\_secret\_secret](#input\_client\_secret\_secret) | Secret Manager secret id, in var.project, holding the scanner client secret. | `string` | n/a | yes |
| <a name="input_custom_vpc"></a> [custom\_vpc](#input\_custom\_vpc) | Network and subnetwork ids of the customer's own network in var.region, for the jobs' egress instead of a subnet in the project network. Only used when vpc\_egress is set. With ALL\_TRAFFIC the customer's network must route out itself. A subnet in another project, such as a Shared VPC host, gets roles/compute.networkUser granted to this project's Cloud Run agent. | <pre>object({<br/>    network    = string<br/>    subnetwork = string<br/>  })</pre> | `null` | no |
| <a name="input_default_labels"></a> [default\_labels](#input\_default\_labels) | Default labels applied to all resources (can be overridden) | `map(string)` | <pre>{<br/>  "component": "upwind",<br/>  "managed_by": "terraform"<br/>}</pre> | no |
| <a name="input_dry_run"></a> [dry\_run](#input\_dry\_run) | The cleaner reports what it would delete and deletes nothing. | `bool` | `false` | no |
| <a name="input_is_saas"></a> [is\_saas](#input\_is\_saas) | The jobs serve SaaS scanners: the cleaner reaches customer projects through their Upwind workload identity provider, and the scaler's account is granted run.invoker on both jobs and access to the two secrets. Outpost jobs use their own service accounts' project-wide grants. | `bool` | `false` | no |
| <a name="input_labels"></a> [labels](#input\_labels) | A map of labels to apply to all resources | `map(string)` | `{}` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the jobs' subnet, router and NAT. It must be unique to the Upwind account deploying it, since more than one Upwind organization can deploy into the same project. | `string` | n/a | yes |
| <a name="input_network"></a> [network](#input\_network) | Name of the project network created by modules/network, which the jobs' subnet is added to when vpc\_egress is set. | `string` | `""` | no |
| <a name="input_project"></a> [project](#input\_project) | The project the jobs run in: the outpost orchestrator project, or the SaaS project. The scaler scales every scanner config in it. | `string` | n/a | yes |
| <a name="input_public_uri_domain"></a> [public\_uri\_domain](#input\_public\_uri\_domain) | The public URI domain. | `string` | `"upwind.io"` | no |
| <a name="input_region"></a> [region](#input\_region) | The region for the jobs, their Scheduler jobs and their subnet. | `string` | `"us-central1"` | no |
| <a name="input_scaler_name"></a> [scaler\_name](#input\_scaler\_name) | Name of the scaler Cloud Run job, which scales every scanner in the project. | `string` | n/a | yes |
| <a name="input_scaler_service_account_email"></a> [scaler\_service\_account\_email](#input\_scaler\_service\_account\_email) | The service account the scaler runs as, and that Cloud Scheduler starts both jobs as. | `string` | n/a | yes |
| <a name="input_secret_version"></a> [secret\_version](#input\_secret\_version) | Secret Manager version for the client id/secret. Defaults to "latest", so a rotated credential is picked up on the next run with no apply. | `string` | `"latest"` | no |
| <a name="input_subnet_ip_cidr_range"></a> [subnet\_ip\_cidr\_range](#input\_subnet\_ip\_cidr\_range) | Range of the jobs' subnet. Cloud Run Direct VPC egress needs a /26 or larger. It must not overlap the scanners' subnets in the project network. | `string` | `"10.255.0.0/26"` | no |
| <a name="input_upwind_infra_region"></a> [upwind\_infra\_region](#input\_upwind\_infra\_region) | The Upwind infrastructure region the jobs report to. | `string` | `"us"` | no |
| <a name="input_vpc_egress"></a> [vpc\_egress](#input\_vpc\_egress) | Direct VPC egress for both jobs, as the project's constraints/run.allowedVPCEgress org policy requires: empty for none, PRIVATE\_RANGES\_ONLY, or ALL\_TRAFFIC, which also creates a router and NAT unless custom\_vpc is set. | `string` | `""` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_cleaner_job_id"></a> [cleaner\_job\_id](#output\_cleaner\_job\_id) | Id of the cleaner Cloud Run job (projects/<project>/locations/<region>/jobs/<name>). |
| <a name="output_cleaner_job_name"></a> [cleaner\_job\_name](#output\_cleaner\_job\_name) | Name of the cleaner Cloud Run job. |
| <a name="output_scaler_job_id"></a> [scaler\_job\_id](#output\_scaler\_job\_id) | Id of the scaler Cloud Run job (projects/<project>/locations/<region>/jobs/<name>). |
| <a name="output_scaler_job_name"></a> [scaler\_job\_name](#output\_scaler\_job\_name) | Name of the scaler Cloud Run job. |
<!-- END_TF_DOCS -->
