variable "allowed_github_organizations" {
  description = "GitHub organizations whose repositories may be trusted by project federated credentials (repository variable ALLOWED_GITHUB_ORGANIZATIONS)."
  type        = list(string)

  validation {
    condition     = length(var.allowed_github_organizations) > 0
    error_message = "allowed_github_organizations must not be empty."
  }
}

variable "platform_codeowner" {
  description = "GitHub team that owns everything outside projects/, e.g. @contoso/platform-team (repository variable PLATFORM_CODEOWNER)."
  type        = string

  validation {
    condition     = can(regex("^@[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]*$", var.platform_codeowner))
    error_message = "platform_codeowner must be a GitHub team in the form @org/team."
  }
}

variable "projects_dir" {
  description = "Directory containing <project>/project.yaml files."
  type        = string
  default     = "../projects"
}

variable "codeowners_file" {
  description = "Path to the CODEOWNERS file used for ownership validation."
  type        = string
  default     = "../.github/CODEOWNERS"
}

# Platform-owned allowlists (this file is CODEOWNED by the platform team).
variable "allowed_graph_delegated_scopes" {
  description = "Microsoft Graph delegated scopes projects may request."
  type        = list(string)
  default     = ["openid", "profile", "email", "offline_access", "User.Read"]
}

variable "allowed_graph_application_permissions" {
  description = "Microsoft Graph application permissions projects may request. Tenant-wide access: keep empty unless reviewed."
  type        = list(string)
  default     = []
}
