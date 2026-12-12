terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.14"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    github = {
      source  = "integrations/github"
      version = "~> 6.4"
    }
  }

  # The very first apply runs with local state (the storage account does not
  # exist yet). Afterwards, copy backend.tf.example to backend.tf and run
  # `terraform init -migrate-state` - see README.md.
}
