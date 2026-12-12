variable "tenant_id" {
  description = "Entra ID tenant ID."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.tenant_id))
    error_message = "tenant_id must be a lowercase GUID."
  }
}

variable "subscription_id" {
  description = "Azure subscription that hosts the Terraform state storage account."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.subscription_id))
    error_message = "subscription_id must be a lowercase GUID."
  }
}

variable "location" {
  description = "Azure region for the state resources."
  type        = string
  default     = "swedencentral"
}

variable "platform_name" {
  description = "Short platform name used in resource names (rg-{platform_name}-tfstate, st{platform_name}tf{hash})."
  type        = string
  default     = "entraid"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", var.platform_name))
    error_message = "platform_name must be 2-10 lowercase alphanumerics starting with a letter."
  }
}

variable "storage_replication_type" {
  description = "Replication type for the state storage account."
  type        = string
  default     = "ZRS"

  validation {
    condition     = contains(["LRS", "ZRS", "GRS", "GZRS", "RAGRS", "RAGZRS"], var.storage_replication_type)
    error_message = "storage_replication_type must be one of LRS, ZRS, GRS, GZRS, RAGRS, RAGZRS."
  }
}

variable "state_retention_days" {
  description = "Soft-delete retention for state blobs and containers."
  type        = number
  default     = 30

  validation {
    condition     = var.state_retention_days >= 7 && var.state_retention_days <= 365
    error_message = "state_retention_days must be between 7 and 365."
  }
}

variable "github_owner" {
  description = "GitHub organization that owns the IaC repository."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$", var.github_owner))
    error_message = "github_owner must be a valid GitHub organization name."
  }
}

variable "github_repository" {
  description = "Name of the repository holding this IaC (without owner)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{1,100}$", var.github_repository))
    error_message = "github_repository must be a valid repository name."
  }
}

variable "platform_team" {
  description = "Slug of the GitHub team that owns the platform (CODEOWNERS for everything outside projects/, required reviewer for apply)."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*$", var.platform_team))
    error_message = "platform_team must be a GitHub team slug (lowercase, hyphens)."
  }
}

variable "additional_apply_reviewer_teams" {
  description = "Extra GitHub team slugs allowed to approve the entra-apply environment."
  type        = list(string)
  default     = []
}

variable "required_approving_review_count" {
  description = "Number of approvals required on pull requests to the default branch."
  type        = number
  default     = 1

  validation {
    condition     = var.required_approving_review_count >= 1 && var.required_approving_review_count <= 6
    error_message = "required_approving_review_count must be between 1 and 6."
  }
}

variable "allowed_github_organizations" {
  description = "GitHub organizations that project federated credentials may trust. Defaults to github_owner."
  type        = list(string)
  default     = []
}
