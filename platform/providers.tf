# Authentication is federated (OIDC) - the workflow sets ARM_CLIENT_ID,
# ARM_TENANT_ID, ARM_SUBSCRIPTION_ID and ARM_USE_OIDC=true. No client secrets
# exist for the pipeline itself.
provider "azuread" {}

# Only used to write client secrets / create certificates in project Key Vaults.
# The pipeline identity holds no subscription-level rights, so automatic
# resource provider registration is disabled.
provider "azurerm" {
  resource_provider_registrations = "none"
  storage_use_azuread             = true

  features {
    key_vault {
      # Vault owners control purge; the pipeline only needs Secrets Officer.
      purge_soft_deleted_secrets_on_destroy      = false
      recover_soft_deleted_secrets               = true
      purge_soft_deleted_certificates_on_destroy = false
      recover_soft_deleted_certificates          = true
    }
  }
}
