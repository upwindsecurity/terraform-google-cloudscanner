variable "name" {
  type        = string
  description = "Name of the network. Firewall rules are prefixed with it. It must be unique to the Upwind account deploying it, since more than one Upwind organization can deploy into the same project."

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,53}[a-z0-9])?$", var.name))
    error_message = "The name must be 1-55 characters of lowercase letters, digits or hyphens, start with a letter and not end with a hyphen, leaving room for the firewall rule suffixes."
  }
}

variable "enable_iap_ssh" {
  type        = bool
  description = "Allow SSH through IAP to scanner instances tagged ssh-enabled."
  default     = true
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
  description = "The orchestrator project the scanners and their jobs are deployed in."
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
