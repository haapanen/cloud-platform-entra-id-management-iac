data "azuread_client_config" "current" {}

data "azuread_application_published_app_ids" "well_known" {}

data "azuread_service_principal" "msgraph" {
  client_id = data.azuread_application_published_app_ids.well_known.result["MicrosoftGraph"]
}

# One identity per pipeline stage so that pull-request plans can never write.
# These are workload identities used as service principals, so they follow the
# sp-{project}-{app}-{stage} naming convention.
resource "azuread_application" "pipeline" {
  for_each = local.github_environments

  display_name            = "sp-platform-entraiac-${each.key}"
  description             = "GitHub Actions ${each.key} identity for ${local.github_full_name}."
  sign_in_audience        = "AzureADMyOrg"
  owners                  = [data.azuread_client_config.current.object_id]
  prevent_duplicate_names = true

  tags = [
    "managed-by:terraform",
    "project:platform",
    "stack:bootstrap",
  ]

  required_resource_access {
    resource_app_id = data.azuread_service_principal.msgraph.client_id

    dynamic "resource_access" {
      for_each = local.graph_permissions[each.key]

      content {
        id   = data.azuread_service_principal.msgraph.app_role_ids[resource_access.value]
        type = "Role"
      }
    }
  }
}

resource "azuread_service_principal" "pipeline" {
  for_each = local.github_environments

  client_id                    = azuread_application.pipeline[each.key].client_id
  owners                       = [data.azuread_client_config.current.object_id]
  app_role_assignment_required = false
}

# Federated identity: GitHub Actions jobs running in the matching GitHub
# environment exchange their OIDC token for an Entra token. No secrets exist.
resource "azuread_application_federated_identity_credential" "pipeline" {
  for_each = local.github_environments

  application_id = azuread_application.pipeline[each.key].id
  display_name   = "github-${each.value}"
  description    = "GitHub Actions environment ${each.value} in ${local.github_full_name}"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "repo:${local.github_full_name}:environment:${each.value}"
}

# Admin consent for the Graph application permissions.
resource "azuread_app_role_assignment" "pipeline_graph" {
  for_each = {
    for pair in flatten([
      for stage, permissions in local.graph_permissions : [
        for permission in permissions : {
          key        = "${stage}/${permission}"
          stage      = stage
          permission = permission
        }
      ]
    ]) : pair.key => pair
  }

  app_role_id         = data.azuread_service_principal.msgraph.app_role_ids[each.value.permission]
  principal_object_id = azuread_service_principal.pipeline[each.value.stage].object_id
  resource_object_id  = data.azuread_service_principal.msgraph.object_id
}
