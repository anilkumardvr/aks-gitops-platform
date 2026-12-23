variable "subscription_id" {
  description = "Azure subscription to deploy into."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant used for cluster and Key Vault access."
  type        = string
}

variable "name" {
  description = "Short workload name used in every resource name."
  type        = string
  default     = "platform"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{2,10}$", var.name))
    error_message = "name must be 3-11 lowercase letters or digits and start with a letter."
  }
}

variable "environment" {
  description = "Environment name."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be dev or prod."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "canadacentral"
}

variable "admin_group_object_ids" {
  description = "Entra ID groups that get cluster admin rights."
  type        = list(string)

  validation {
    condition     = length(var.admin_group_object_ids) > 0
    error_message = "Set at least one admin group: local cluster accounts are disabled."
  }
}

variable "api_server_authorized_ip_ranges" {
  description = "Public CIDR ranges allowed to reach the Kubernetes API and Key Vault."
  type        = list(string)

  validation {
    condition     = length(var.api_server_authorized_ip_ranges) > 0 && !contains(var.api_server_authorized_ip_ranges, "0.0.0.0/0")
    error_message = "List specific ranges. 0.0.0.0/0 is not allowed."
  }
}

variable "node_vm_size" {
  description = "VM size for both node pools. Needs a local disk of at least 64 GB for the ephemeral OS disk."
  type        = string
  default     = "Standard_D2ds_v5"
}
