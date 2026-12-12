data "github_repository" "this" {
  full_name = "${var.github_owner}/${var.github_repository}"
}

data "github_team" "apply_reviewers" {
  for_each = toset(concat([var.platform_team], var.additional_apply_reviewer_teams))

  slug         = each.value
  summary_only = true
}

# --------------------------------------------------------------------------
# Environments - the OIDC subjects of the pipeline identities are bound to these
# --------------------------------------------------------------------------

resource "github_repository_environment" "plan" {
  repository  = data.github_repository.this.name
  environment = local.github_environments.plan
}

resource "github_repository_environment" "apply" {
  repository          = data.github_repository.this.name
  environment         = local.github_environments.apply
  prevent_self_review = true
  can_admins_bypass   = false

  reviewers {
    teams = [for team in data.github_team.apply_reviewers : team.id]
  }

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

# Only the default branch may deploy to entra-apply (and thus get a token for
# the write identity).
resource "github_repository_environment_deployment_policy" "apply_default_branch" {
  repository     = data.github_repository.this.name
  environment    = github_repository_environment.apply.environment
  branch_pattern = data.github_repository.this.default_branch
}

resource "github_actions_environment_variable" "client_id" {
  for_each = local.github_environments

  repository    = data.github_repository.this.name
  environment   = each.key == "plan" ? github_repository_environment.plan.environment : github_repository_environment.apply.environment
  variable_name = "AZURE_CLIENT_ID"
  value         = azuread_application.pipeline[each.key].client_id
}

# --------------------------------------------------------------------------
# Repository-level variables consumed by .github/workflows/*
# --------------------------------------------------------------------------

resource "github_actions_variable" "this" {
  for_each = {
    AZURE_TENANT_ID              = var.tenant_id
    AZURE_SUBSCRIPTION_ID        = var.subscription_id
    TFSTATE_RESOURCE_GROUP       = azurerm_resource_group.tfstate.name
    TFSTATE_STORAGE_ACCOUNT      = azurerm_storage_account.tfstate.name
    TFSTATE_CONTAINER            = azurerm_storage_container.tfstate.name
    TFSTATE_KEY                  = local.platform_state_key
    PLATFORM_CODEOWNER           = local.platform_codeowner
    ALLOWED_GITHUB_ORGANIZATIONS = jsonencode(local.allowed_github_organizations)
  }

  repository    = data.github_repository.this.name
  variable_name = each.key
  value         = each.value
}

# --------------------------------------------------------------------------
# Default branch protection: code owner review + green validate/plan checks
# --------------------------------------------------------------------------

resource "github_repository_ruleset" "default_branch" {
  name        = "default-branch-protection"
  repository  = data.github_repository.this.name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    creation                = false
    deletion                = true
    non_fast_forward        = true
    required_linear_history = true

    pull_request {
      required_approving_review_count   = var.required_approving_review_count
      require_code_owner_review         = true
      dismiss_stale_reviews_on_push     = true
      require_last_push_approval        = true
      required_review_thread_resolution = true
    }

    required_status_checks {
      strict_required_status_checks_policy = true

      required_check {
        context = "validate"
      }

      required_check {
        context = "plan"
      }
    }
  }
}
