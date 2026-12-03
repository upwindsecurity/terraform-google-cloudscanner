# Upwind Cloud Scanner Project Network Module for Google Cloud

This Terraform module deploys the network that every outpost Cloud Scanner in one orchestrator project shares. Apply it once per project, before `modules/main` and `modules/jobs`, and pass its `name` output to both as `network`. Destroy it only after every scanner and the project's jobs are gone.

The module creates:

- VPC network, with no subnets of its own: each scanner and the project's jobs add their own
- Firewall rule allowing SSH through IAP to instances tagged `ssh-enabled` (optional)

## Usage

```hcl
module "cloudscanner_network" {
  source = "upwindsecurity/cloudscanner/google//modules/network"

  project      = "my-orchestrator-project"
  name         = "upwind-abcde"
  access_token = var.access_token
}
```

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
| [google_compute_firewall.iap_ssh](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_firewall) | resource |
| [google_compute_network.project](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/compute_network) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_access_token"></a> [access\_token](#input\_access\_token) | An OAuth access token to authenticate with Google Cloud. Leave unset to use the provider's ambient credentials (Application Default Credentials, e.g. from `gcloud auth application-default login` or a CI workload identity). | `string` | `null` | no |
| <a name="input_default_labels"></a> [default\_labels](#input\_default\_labels) | Default labels applied to all resources (can be overridden) | `map(string)` | <pre>{<br/>  "component": "upwind",<br/>  "managed_by": "terraform"<br/>}</pre> | no |
| <a name="input_enable_iap_ssh"></a> [enable\_iap\_ssh](#input\_enable\_iap\_ssh) | Allow SSH through IAP to scanner instances tagged ssh-enabled. | `bool` | `true` | no |
| <a name="input_labels"></a> [labels](#input\_labels) | A map of labels to apply to all resources | `map(string)` | `{}` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the network. Firewall rules are prefixed with it. It must be unique to the Upwind account deploying it, since more than one Upwind organization can deploy into the same project. | `string` | n/a | yes |
| <a name="input_project"></a> [project](#input\_project) | The orchestrator project the scanners and their jobs are deployed in. | `string` | n/a | yes |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_id"></a> [id](#output\_id) | The network's id (projects/<project>/global/networks/<name>). |
| <a name="output_name"></a> [name](#output\_name) | The network's name, to pass as network to modules/main and modules/jobs. |
<!-- END_TF_DOCS -->
