provider "azurerm" {
  subscription_id = var.subscription_id
  tenant_id       = var.tenant_id

  # Shared keys are disabled on the state account; data plane goes through Entra ID.
  storage_use_azuread = true

  features {
    resource_group {
      prevent_deletion_if_contains_resources = true
    }
  }
}

provider "azuread" {
  tenant_id = var.tenant_id
}

# Authenticates with the GITHUB_TOKEN environment variable (or `gh auth token`).
# The token needs admin rights on the repository and read:org for team lookups.
provider "github" {
  owner = var.github_owner
}
