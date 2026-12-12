locals {
  github_full_name = data.github_repository.this.full_name

  # GitHub environments used by the platform pipeline. Their names are part of
  # the OIDC subject, so changing them rotates trust.
  github_environments = {
    plan  = "entra-plan"
    apply = "entra-apply"
  }

  platform_state_key = "entra-id-platform.tfstate"

  resource_group_name  = "rg-${var.platform_name}-tfstate"
  storage_account_name = "st${var.platform_name}tf${substr(sha1(var.subscription_id), 0, 6)}"
  state_container_name = "tfstate"

  # Least privilege Microsoft Graph application permissions per pipeline stage.
  # - plan only reads.
  # - apply can only modify the app registrations it owns (it is added as owner
  #   of every app it creates), never arbitrary apps in the tenant.
  #   Application.Read.All lets it look up the scopes/app roles of APIs it
  #   requests permissions to (Microsoft Graph, APIs of other projects).
  #   AppRoleAssignment.ReadWrite.All is deliberately NOT granted: it would
  #   let the pipeline grant any permission to anyone. App role assignments
  #   are managed outside this repo.
  graph_permissions = {
    plan  = ["Application.Read.All", "User.Read.All"]
    apply = ["Application.ReadWrite.OwnedBy", "Application.Read.All", "User.Read.All"]
  }

  allowed_github_organizations = length(var.allowed_github_organizations) > 0 ? var.allowed_github_organizations : [var.github_owner]

  platform_codeowner = "@${var.github_owner}/${var.platform_team}"

  common_tags = {
    managed-by = "terraform"
    stack      = "bootstrap"
    repository = local.github_full_name
  }
}
