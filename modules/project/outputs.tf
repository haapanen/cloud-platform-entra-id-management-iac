output "applications" {
  description = "App registrations keyed by <application>-<environment>."
  value = {
    for key, instance in local.instances : key => {
      display_name                = instance.display_name
      application                 = instance.application
      type                        = instance.type
      environment                 = instance.environment
      client_id                   = azuread_application.this[key].client_id
      application_object_id       = azuread_application.this[key].object_id
      service_principal_object_id = azuread_service_principal.this[key].object_id
      credential_type             = instance.credential == null ? null : instance.credential.type
      credential_key_vault_id = (
        instance.credential == null ? null :
        instance.credential.type == "client_secret" ? azurerm_key_vault_secret.client_secret[key].versionless_id :
        azurerm_key_vault_certificate.this[key].versionless_id
      )
      federated_subjects = [
        for fc in values(local.federated_credentials) : azuread_application_federated_identity_credential.github[fc.key].subject
        if fc.instance == key
      ]
    }
  }
}
