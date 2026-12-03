variable "name" {
  type        = string
  description = "Name of the jobs' subnet, router and NAT. It must be unique to the Upwind account deploying it, since more than one Upwind organization can deploy into the same project."

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", var.name))
    error_message = "The name must be 1-63 characters of lowercase letters, digits or hyphens, start with a letter and not end with a hyphen."
  }
}

### Network

variable "vpc_egress" {
  type        = string
  description = "Direct VPC egress for both jobs, as the project's constraints/run.allowedVPCEgress org policy requires: empty for none, PRIVATE_RANGES_ONLY, or ALL_TRAFFIC, which also creates a router and NAT unless custom_vpc is set."
  default     = ""

  validation {
    condition     = contains(["", "PRIVATE_RANGES_ONLY", "ALL_TRAFFIC"], var.vpc_egress)
    error_message = "vpc_egress must be empty, PRIVATE_RANGES_ONLY or ALL_TRAFFIC."
  }
}

variable "network" {
  type        = string
  description = "Name of the project network created by modules/network, which the jobs' subnet is added to when vpc_egress is set."
  default     = ""

  validation {
    condition     = var.vpc_egress == "" || var.custom_vpc != null || var.network != ""
    error_message = "vpc_egress needs network or custom_vpc."
  }

  validation {
    condition     = var.network == "" || var.custom_vpc == null
    error_message = "Set at most one of network and custom_vpc."
  }
}

variable "custom_vpc" {
  type = object({
    network    = string
    subnetwork = string
  })
  description = "Network and subnetwork ids of the customer's own network in var.region, for the jobs' egress instead of a subnet in the project network. With ALL_TRAFFIC the customer's network must route out itself. A subnet in another project, such as a Shared VPC host, gets roles/compute.networkUser granted to this project's Cloud Run agent."
  default     = null

  validation {
    condition     = var.custom_vpc == null || var.vpc_egress != ""
    error_message = "custom_vpc needs vpc_egress."
  }

  validation {
    condition = var.custom_vpc == null || (
      can(regex("^projects/[^/]+/global/networks/[^/]+$", var.custom_vpc.network)) &&
      can(regex("^projects/[^/]+/regions/${var.region}/subnetworks/[^/]+$", var.custom_vpc.subnetwork))
    )
    error_message = "custom_vpc needs ids: projects/<project>/global/networks/<name> and projects/<project>/regions/<region>/subnetworks/<name>, in var.region."
  }
}

variable "subnet_ip_cidr_range" {
  type        = string
  description = "Range of the jobs' subnet. Cloud Run Direct VPC egress needs a /26 or larger. It must not overlap the scanners' subnets in the project network."
  default     = "10.255.0.0/26"

  validation {
    condition     = can(cidrnetmask(var.subnet_ip_cidr_range)) && tonumber(split("/", var.subnet_ip_cidr_range)[1]) <= 26
    error_message = "subnet_ip_cidr_range must be an IPv4 range of /26 or larger."
  }
}

### Jobs

variable "scaler_name" {
  type        = string
  description = "Name of the scaler Cloud Run job, which scales every scanner in the project."

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,51}[a-z0-9])?$", var.scaler_name))
    error_message = "The name must be 1-53 characters of lowercase letters, digits or hyphens, start with a letter and not end with a hyphen, leaving room for the -scheduler suffix."
  }
}

variable "scaler_service_account_email" {
  type        = string
  description = "The service account the scaler runs as, and that Cloud Scheduler starts both jobs as."
}

variable "is_saas" {
  type        = bool
  description = "The jobs serve SaaS scanners: the cleaner reaches customer projects through their Upwind workload identity provider, and the scaler's account is granted run.invoker on both jobs and access to the two secrets. Outpost jobs use their own service accounts' project-wide grants."
  default     = false
}

variable "cleaner_name" {
  type        = string
  description = "Name of the cleaner Cloud Run job, which deletes the scan disks and snapshots scans leave behind."

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,51}[a-z0-9])?$", var.cleaner_name))
    error_message = "The name must be 1-53 characters of lowercase letters, digits or hyphens, start with a letter and not end with a hyphen, leaving room for the -scheduler suffix."
  }
}

variable "cleaner_service_account_email" {
  type        = string
  description = "The service account the cleaner runs as: the one that created the scan disks and snapshots. With is_saas it must be the scaler's account, which holds the secret grant."

  validation {
    condition     = !var.is_saas || var.cleaner_service_account_email == var.scaler_service_account_email
    error_message = "With is_saas the cleaner must run as the scaler's service account."
  }
}

variable "dry_run" {
  type        = bool
  description = "The cleaner reports what it would delete and deletes nothing."
  default     = false
}

variable "client_id_secret" {
  type        = string
  description = "Secret Manager secret id, in var.project, holding the scanner client id."
}

variable "client_secret_secret" {
  type        = string
  description = "Secret Manager secret id, in var.project, holding the scanner client secret."
}

variable "secret_version" {
  type        = string
  description = "Secret Manager version for the client id/secret. Defaults to \"latest\", so a rotated credential is picked up on the next run with no apply."
  default     = "latest"

  validation {
    condition     = var.secret_version == "latest" || can(regex("^[1-9][0-9]*$", var.secret_version))
    error_message = "The secret_version must be \"latest\" or a positive integer version number (e.g. \"3\")."
  }
}

variable "binary_authorization_policy" {
  type        = string
  description = "Binary Authorization policy for both jobs. Only needed where a GCP org policy (constraints/run.allowedBinaryAuthorizationPolicies) requires Cloud Run resources to declare one. Empty leaves it unset; \"default\" uses the project's default Binary Authorization policy; otherwise the full name of a Cloud Run platform policy (projects/<project>/platforms/cloudRun/policies/<policy>). Both images must then be allowed by that policy."
  default     = ""

  validation {
    condition     = var.binary_authorization_policy == "" || var.binary_authorization_policy == "default" || can(regex("^projects/[^/]+/platforms/cloudRun/policies/[^/]+$", var.binary_authorization_policy))
    error_message = "binary_authorization_policy must be empty, \"default\", or projects/<project>/platforms/cloudRun/policies/<policy>."
  }
}

### Upwind Related

variable "public_uri_domain" {
  type        = string
  description = "The public URI domain."
  default     = "upwind.io"

  validation {
    condition     = contains(["upwind.io", "upwind.dev"], var.public_uri_domain)
    error_message = "The public_uri_domain must be either 'upwind.io' or 'upwind.dev'."
  }
}

variable "upwind_infra_region" {
  type        = string
  description = "The Upwind infrastructure region the jobs report to."
  default     = "us"

  validation {
    condition     = can(regex("^(ap|au|ca|us|eu|me|pdc01|pdc02)$", var.upwind_infra_region))
    error_message = "The Upwind infrastructure region must be one of 'ap', 'au', 'ca', 'us', 'eu', 'me', 'pdc01' or 'pdc02'"
  }
}

### Google Cloud Related

variable "access_token" {
  description = "An OAuth access token to authenticate with Google Cloud. Leave unset to use the provider's ambient credentials (Application Default Credentials, e.g. from `gcloud auth application-default login` or a CI workload identity)."
  type        = string
  default     = null
  sensitive   = true
}

variable "project" {
  type        = string
  description = "The project the jobs run in: the outpost orchestrator project, or the SaaS project. The scaler scales every scanner config in it."
}

variable "region" {
  type        = string
  description = "The region for the jobs, their Scheduler jobs and their subnet."
  default     = "us-central1"
}

variable "labels" {
  description = "A map of labels to apply to all resources"
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for k, v in var.labels :
      can(regex("^[a-z0-9_-]{1,63}$", k)) && can(regex("^[a-z0-9_-]{0,63}$", v))
    ])
    error_message = "Label keys must be 1-63 characters and label values must be 0-63 characters of lowercase letters, numbers, underscores, or hyphens."
  }
}

variable "default_labels" {
  description = "Default labels applied to all resources (can be overridden)"
  type        = map(string)
  default = {
    managed_by = "terraform"
    component  = "upwind"
  }
}
