output "tfstate_resource_group_name" {
  value = azurerm_resource_group.tfstate.name
}

output "tfstate_storage_account_name" {
  value = azurerm_storage_account.tfstate.name
}

output "tfstate_container_name" {
  value = azurerm_storage_container.tfstate.name
}

output "platform_state_key" {
  value = local.platform_state_key
}

output "pipeline_client_ids" {
  description = "Client IDs of the plan/apply pipeline identities."
  value       = { for stage, app in azuread_application.pipeline : stage => app.client_id }
}

output "pipeline_service_principal_object_ids" {
  value = { for stage, sp in azuread_service_principal.pipeline : stage => sp.object_id }
}

output "github_environments" {
  value = local.github_environments
}
