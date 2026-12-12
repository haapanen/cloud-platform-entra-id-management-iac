terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.14"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }

  # Partial configuration: storage account, container and key are injected by
  # the workflow from the repository variables written by bootstrap/.
  backend "azurerm" {
    use_oidc         = true
    use_azuread_auth = true
  }
}
