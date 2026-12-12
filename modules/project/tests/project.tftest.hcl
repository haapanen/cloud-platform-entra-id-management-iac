# Unit tests for naming and validation rules. Run: terraform -chdir=modules/project test
# Mock providers mean no Azure credentials are needed.

mock_provider "azuread" {
  mock_data "azuread_client_config" {
    defaults = {
      object_id = "99999999-9999-9999-9999-999999999999"
      tenant_id = "88888888-8888-8888-8888-888888888888"
    }
  }

  mock_data "azuread_users" {
    defaults = {
      object_ids = ["11111111-1111-1111-1111-111111111111"]
    }
  }

  mock_data "azuread_application_published_app_ids" {
    defaults = {
      result = { MicrosoftGraph = "00000003-0000-0000-c000-000000000000" }
    }
  }

  mock_data "azuread_service_principal" {
    defaults = {
      client_id = "00000003-0000-0000-c000-000000000000"
      oauth2_permission_scope_ids = {
        openid       = "37f7f235-527c-4136-accd-4a02d197296e"
        profile      = "14dad69e-099b-42c9-810b-d002981feec1"
        "User.Read"  = "e1fe6dd8-ba31-4d61-89e7-88639da4683d"
        "Notes.Read" = "aaaaaaaa-0000-0000-0000-000000000001"
      }
      app_role_ids = {
        "Notes.Process" = "aaaaaaaa-0000-0000-0000-000000000002"
        "User.Read.All" = "df021288-bdef-4463-88db-98f22de89214"
      }
    }
  }

  mock_resource "azuread_service_principal" {
    defaults = {
      object_id = "5e000000-0000-0000-0000-000000000000"
    }
  }

  mock_resource "azuread_application" {
    defaults = {
      id        = "/applications/00000000-0000-0000-0000-000000000001"
      client_id = "00000000-0000-0000-0000-0000000000c1"
    }
  }
}

mock_provider "azurerm" {
  mock_resource "azurerm_key_vault_certificate" {
    defaults = {
      certificate_data = "3082"
      certificate_attribute = [{
        created        = "2026-12-12T00:00:00Z"
        enabled        = true
        expires        = "2027-12-12T00:00:00Z"
        not_before     = "2026-12-12T00:00:00Z"
        recovery_level = "Recoverable"
        updated        = "2026-12-12T00:00:00Z"
      }]
    }
  }
}

mock_provider "time" {
  mock_resource "time_rotating" {
    defaults = {
      id               = "2026-12-12T00:00:00Z"
      rfc3339          = "2026-12-12T00:00:00Z"
      rotation_rfc3339 = "2027-03-12T00:00:00Z"
    }
  }
}

variables {
  allowed_github_organizations = ["contoso"]
  codeowners                   = ["@contoso/todos-team"]

  project = {
    name        = "todos"
    code_owners = ["@contoso/todos-team"]
    owners      = ["alice@contoso.com"]
    applications = [
      {
        name                  = "deploy"
        type                  = "service_principal"
        environments          = ["dev", "test", "prod"]
        federated_credentials = [{ repository = "contoso/todos-infra" }]
      },
      {
        name         = "web"
        type         = "application"
        environments = ["dev", "prod"]
        credential = {
          type = "client_secret"
          key_vaults = {
            dev  = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-todos-dev/providers/Microsoft.KeyVault/vaults/kv-todos-dev"
            prod = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/rg-todos-prod/providers/Microsoft.KeyVault/vaults/kv-todos-prod"
          }
        }
      },
      {
        name         = "sync"
        type         = "service_principal"
        environments = ["dev"]
        credential = {
          type            = "certificate"
          validity_months = 6
          key_vaults = {
            dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg-todos-dev/providers/Microsoft.KeyVault/vaults/kv-todos-dev"
          }
        }
      },
    ]
  }
}

# ---------------------------------------------------------------------------
# Happy path
# ---------------------------------------------------------------------------

run "naming_convention" {
  command = apply

  assert {
    condition     = azuread_application.this["deploy-dev"].display_name == "sp-todos-deploy-dev"
    error_message = "service_principal identities must be named sp-{project}-{app}-{env}."
  }

  assert {
    condition     = azuread_application.this["web-prod"].display_name == "app-todos-web-prod"
    error_message = "application identities must be named app-{project}-{app}-{env}."
  }

  assert {
    condition     = length(azuread_application.this) == 6
    error_message = "Expected one identity per application x environment (3 + 2 + 1)."
  }

  assert {
    condition     = length(azuread_service_principal.this) == 6
    error_message = "Every app registration needs a service principal."
  }

  assert {
    condition     = contains(azuread_application.this["deploy-dev"].owners, "99999999-9999-9999-9999-999999999999")
    error_message = "The pipeline identity must stay owner (Application.ReadWrite.OwnedBy)."
  }
}

run "federated_credentials" {
  command = apply

  assert {
    condition     = azuread_application_federated_identity_credential.github["deploy-prod/contoso/todos-infra"].subject == "repo:contoso/todos-infra:environment:prod"
    error_message = "Federated subject must be bound to the GitHub environment named like the Entra environment."
  }

  assert {
    condition     = azuread_application_federated_identity_credential.github["deploy-dev/contoso/todos-infra"].issuer == "https://token.actions.githubusercontent.com"
    error_message = "Unexpected issuer."
  }

  assert {
    condition     = length(azuread_application_federated_identity_credential.github) == 3
    error_message = "Expected one federated credential per environment."
  }
}

run "client_secret_to_key_vault" {
  command = apply

  assert {
    condition     = azurerm_key_vault_secret.client_secret["web-dev"].name == "app-todos-web-dev-client-secret"
    error_message = "Secret name must be {display_name}-client-secret."
  }

  assert {
    condition     = endswith(azurerm_key_vault_secret.client_secret["web-prod"].key_vault_id, "/vaults/kv-todos-prod")
    error_message = "Secret must go to the vault of its own environment."
  }

  assert {
    condition     = azuread_application_password.this["web-dev"].end_date == "2027-04-11T00:00:00Z"
    error_message = "Secret must expire 30 days after the next rotation."
  }

  assert {
    condition     = length(azurerm_key_vault_secret.client_secret) == 2
    error_message = "Only identities with a client_secret credential get secrets."
  }
}

run "certificate_on_service_principal" {
  command = apply

  assert {
    condition     = azurerm_key_vault_certificate.this["sync-dev"].name == "sp-todos-sync-dev-cert"
    error_message = "Certificate name must be {display_name}-cert."
  }

  assert {
    condition     = azurerm_key_vault_certificate.this["sync-dev"].certificate_policy[0].x509_certificate_properties[0].subject == "CN=sp-todos-sync-dev"
    error_message = "Certificate subject must be the identity name."
  }

  assert {
    condition     = azurerm_key_vault_certificate.this["sync-dev"].certificate_policy[0].x509_certificate_properties[0].validity_in_months == 6
    error_message = "validity_months not applied."
  }

  assert {
    condition     = azuread_application_certificate.this["sync-dev"].end_date == "2027-12-12T00:00:00Z"
    error_message = "Entra key credential must expire with the Key Vault certificate."
  }

  assert {
    condition     = length(azuread_application_certificate.this) == 1 && length(azuread_application_password.this) == 2
    error_message = "Certificate identities must not get a password and vice versa."
  }
}

# ---------------------------------------------------------------------------
# Validation failures
# ---------------------------------------------------------------------------

run "rejects_invalid_project_name" {
  command = plan
  variables {
    codeowners = ["@contoso/todos-team"]
    project = {
      name         = "To-dos"
      code_owners  = ["@contoso/todos-team"]
      owners       = ["alice@contoso.com"]
      applications = [{ name = "api", type = "service_principal", environments = ["dev"] }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_application_name" {
  command = plan
  variables {
    project = {
      name         = "todos"
      code_owners  = ["@contoso/todos-team"]
      owners       = ["alice@contoso.com"]
      applications = [{ name = "my-api", type = "service_principal", environments = ["dev"] }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_unknown_type" {
  command = plan
  variables {
    project = {
      name         = "todos"
      code_owners  = ["@contoso/todos-team"]
      owners       = ["alice@contoso.com"]
      applications = [{ name = "api", type = "managed_identity", environments = ["dev"] }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_unknown_environment" {
  command = plan
  variables {
    project = {
      name         = "todos"
      code_owners  = ["@contoso/todos-team"]
      owners       = ["alice@contoso.com"]
      applications = [{ name = "api", type = "service_principal", environments = ["dev", "staging"] }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_duplicate_applications" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        { name = "api", type = "service_principal", environments = ["dev"] },
        { name = "api", type = "application", environments = ["prod"] },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_owner" {
  command = plan
  variables {
    project = {
      name         = "todos"
      code_owners  = ["@contoso/todos-team"]
      owners       = ["alice"]
      applications = [{ name = "api", type = "service_principal", environments = ["dev"] }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_federation_on_application_type" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name                  = "web"
        type                  = "application"
        environments          = ["dev"]
        federated_credentials = [{ repository = "contoso/web" }]
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_repository_outside_allowed_orgs" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name                  = "deploy"
        type                  = "service_principal"
        environments          = ["dev"]
        federated_credentials = [{ repository = "evil-corp/todos-infra" }]
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_unknown_credential_type" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "worker"
        type         = "service_principal"
        environments = ["dev"]
        credential   = { type = "password", key_vaults = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" } }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_rotation_days_on_certificate" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "worker"
        type         = "service_principal"
        environments = ["dev"]
        credential   = { type = "certificate", rotation_days = 90, key_vaults = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" } }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_validity_months_on_client_secret" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "worker"
        type         = "service_principal"
        environments = ["dev"]
        credential   = { type = "client_secret", validity_months = 12, key_vaults = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" } }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_too_long_certificate_validity" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "worker"
        type         = "service_principal"
        environments = ["dev"]
        credential   = { type = "certificate", validity_months = 36, key_vaults = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" } }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_missing_key_vault_for_environment" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "web"
        type         = "application"
        environments = ["dev", "prod"]
        credential = {
          type       = "client_secret"
          key_vaults = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" }
        }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_key_vault_id" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "web"
        type         = "application"
        environments = ["dev"]
        credential   = { type = "certificate", key_vaults = { dev = "kv-todos-dev" } }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_short_rotation" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [{
        name         = "web"
        type         = "application"
        environments = ["dev"]
        credential = {
          type          = "client_secret"
          rotation_days = 7
          key_vaults    = { dev = "/subscriptions/11111111-1111-1111-1111-111111111111/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv-todos-dev" }
        }
      }]
    }
  }
  expect_failures = [var.project]
}

run "rejects_codeowners_mismatch" {
  command = plan
  variables {
    codeowners = ["@contoso/someone-else"]
  }
  expect_failures = [var.codeowners]
}

run "rejects_missing_codeowners_entry" {
  command = plan
  variables {
    codeowners = null
  }
  expect_failures = [var.codeowners]
}

# ---------------------------------------------------------------------------
# Sign-in settings, exposed API, API permissions
# ---------------------------------------------------------------------------

run "web_app_with_api" {
  command = apply
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "api"
          type         = "application"
          environments = ["dev", "prod"]
          api = {
            scopes    = [{ value = "Todos.Read" }]
            app_roles = [{ value = "Todos.Process" }]
          }
        },
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web = {
            redirect_uris = {
              dev  = ["https://web.dev.contoso.com/signin-oidc", "http://localhost:5000/signin-oidc"]
              prod = ["https://web.contoso.com/signin-oidc"]
            }
            logout_urls    = { prod = "https://web.contoso.com/signout-oidc" }
            implicit_grant = { id_token = ["dev"] }
          }
          spa                     = { redirect_uris = { dev = ["http://localhost:3000/"] } }
          public_client           = { redirect_uris = { prod = ["msal00000000-0000-0000-0000-0000000000c1://auth"] } }
          group_membership_claims = ["SecurityGroup"]
          optional_claims         = { id_token = ["email"] }
          api_permissions = [
            { api = "MicrosoftGraph", delegated = ["openid", "User.Read"] },
            { api = "app-todos-api-{env}", delegated = ["Todos.Read"] },
            { api = "app-notes-api-{env}", delegated = ["Notes.Read"] },
          ]
        },
        {
          name            = "sync"
          type            = "service_principal"
          environments    = ["prod"]
          api_permissions = [{ api = "app-todos-api-{env}", application = ["Todos.Process"] }]
        },
      ]
    }
  }

  assert {
    condition     = contains(azuread_application.this["web-dev"].web[0].redirect_uris, "http://localhost:5000/signin-oidc")
    error_message = "dev redirect URIs missing."
  }

  assert {
    condition     = toset(azuread_application.this["web-prod"].web[0].redirect_uris) == toset(["https://web.contoso.com/signin-oidc"])
    error_message = "prod must only get its own redirect URIs."
  }

  assert {
    condition     = azuread_application.this["web-dev"].web[0].implicit_grant[0].id_token_issuance_enabled && !azuread_application.this["web-prod"].web[0].implicit_grant[0].id_token_issuance_enabled
    error_message = "Implicit grant must follow the per-environment list."
  }

  assert {
    condition     = azuread_application.this["web-prod"].web[0].logout_url == "https://web.contoso.com/signout-oidc"
    error_message = "logout URL not applied."
  }

  assert {
    condition     = length(azuread_application.this["web-prod"].single_page_application[0].redirect_uris) == 0
    error_message = "SPA URIs for dev leaked into prod."
  }

  assert {
    condition     = azuread_application_identifier_uri.this["api-prod"].identifier_uri == "api://${azuread_application.this["api-prod"].client_id}"
    error_message = "Identifier URI must be api://{client_id}."
  }

  assert {
    condition     = !contains(keys(azuread_application_identifier_uri.this), "web-prod")
    error_message = "Only applications with an api block get an identifier URI."
  }

  assert {
    condition = (
      [for s in azuread_application.this["api-prod"].api[0].oauth2_permission_scope : s.id][0] ==
      uuidv5("url", "https://entra-platform/app-todos-api-prod/scope/Todos.Read")
    )
    error_message = "Scope IDs must be deterministic."
  }

  assert {
    condition     = toset(azuread_application_api_access.this["web-prod/app-todos-api-prod"].scope_ids) == toset([uuidv5("url", "https://entra-platform/app-todos-api-prod/scope/Todos.Read")])
    error_message = "Same-project API permission must resolve to the target's own (prod) scope ID."
  }

  assert {
    condition     = toset(azuread_application_api_access.this["sync-prod/app-todos-api-prod"].role_ids) == toset([uuidv5("url", "https://entra-platform/app-todos-api-prod/role/Todos.Process")])
    error_message = "Same-project app role must resolve deterministically."
  }

  assert {
    condition     = toset(azuread_application_api_access.this["web-dev/MicrosoftGraph"].scope_ids) == toset(["37f7f235-527c-4136-accd-4a02d197296e", "e1fe6dd8-ba31-4d61-89e7-88639da4683d"])
    error_message = "Graph scopes must be resolved from the Graph service principal."
  }

  assert {
    condition     = contains(keys(azuread_application_api_access.this), "web-dev/app-notes-api-dev")
    error_message = "{env} placeholder must resolve per environment."
  }
}

run "rejects_web_on_service_principal" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "worker"
          type         = "service_principal"
          environments = ["dev", "prod"]
          web          = { redirect_uris = { dev = ["https://worker.contoso.com"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_multitenant_service_principal" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name             = "worker"
          type             = "service_principal"
          environments     = ["dev", "prod"]
          sign_in_audience = "AzureADMultipleOrgs"
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_personal_accounts" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name             = "web"
          type             = "application"
          environments     = ["dev", "prod"]
          sign_in_audience = "AzureADandPersonalMicrosoftAccount"
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_localhost_in_prod" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { redirect_uris = { prod = ["http://localhost:5000/signin-oidc"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_wildcard_redirect" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { redirect_uris = { dev = ["https://*.contoso.com/signin-oidc"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_plain_http_redirect" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          spa          = { redirect_uris = { dev = ["http://web.contoso.com"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_http_logout_in_prod" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { logout_urls = { prod = "http://localhost/signout" } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_redirect_for_undeployed_env" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { redirect_uris = { test = ["https://web.test.contoso.com"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_empty_redirect_list" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { redirect_uris = { dev = [] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_duplicate_redirect" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          spa          = { redirect_uris = { dev = ["https://a.contoso.com/", "https://a.contoso.com/"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_http_custom_scheme_public_client" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name          = "web"
          type          = "application"
          environments  = ["dev", "prod"]
          public_client = { redirect_uris = { dev = ["http://desktop.contoso.com"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_implicit_grant_in_prod" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          web          = { implicit_grant = { access_token = ["prod"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_group_claims_all" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name                    = "web"
          type                    = "application"
          environments            = ["dev", "prod"]
          group_membership_claims = ["All"]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_optional_claim" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "web"
          type            = "application"
          environments    = ["dev", "prod"]
          optional_claims = { id_token = ["Email Address"] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_scope_value" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          api          = { scopes = [{ value = "Todos Read" }] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_duplicate_scope" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          api          = { scopes = [{ value = "A.Read" }, { value = "A.Read" }] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_scope_type" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          api          = { scopes = [{ value = "A.Read", type = "Everyone" }] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_invalid_member_type" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev", "prod"]
          api          = { app_roles = [{ value = "A.Admin", allowed_member_types = ["Group"] }] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_api_on_service_principal" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "worker"
          type         = "service_principal"
          environments = ["dev", "prod"]
          api          = { scopes = [{ value = "A.Read" }] }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_hardcoded_env_api" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-notes-api-prod", application = ["Notes.Process"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_permission_without_scopes" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-notes-api-{env}" }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_redirect_without_path" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "web"
          type         = "application"
          environments = ["dev"]
          web          = { redirect_uris = { dev = ["https://web.contoso.com"] } }
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_duplicate_api_permission" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-notes-api-{env}", application = ["A"] }, { api = "app-notes-api-{env}", application = ["B"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_delegated_on_service_principal" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "MicrosoftGraph", delegated = ["User.Read"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_graph_delegated_not_allowlisted" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "web"
          type            = "application"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "MicrosoftGraph", delegated = ["Mail.ReadWrite"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_graph_application_permission" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "MicrosoftGraph", application = ["User.Read.All"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_graph_by_client_id_not_allowlisted" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "00000003-0000-0000-c000-000000000000", application = ["Directory.ReadWrite.All"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_same_project_unknown_scope" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "api"
          type         = "application"
          environments = ["dev", "prod"]
          api = {
            scopes    = [{ value = "Todos.Read" }]
            app_roles = [{ value = "Todos.Process" }]
          }
        },
        {
          name            = "web"
          type            = "application"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-todos-api-{env}", delegated = ["Todos.Delete"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_same_project_user_only_role" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "api"
          type         = "application"
          environments = ["dev", "prod"]
          api = {
            scopes    = [{ value = "Todos.Read" }]
            app_roles = [{ value = "Todos.Process", allowed_member_types = ["User"] }]
          }
        },
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-todos-api-{env}", application = ["Todos.Process"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_same_project_missing_env" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name         = "api"
          type         = "application"
          environments = ["dev", "prod"]
          api = {
            scopes    = [{ value = "Todos.Read" }]
            app_roles = [{ value = "Todos.Process" }]
          }
        },
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["test"]
          api_permissions = [{ api = "app-todos-api-{env}", application = ["Todos.Process"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "rejects_same_project_unknown_app" {
  command = plan
  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "app-todos-nothere-{env}", application = ["X"] }]
        },
      ]
    }
  }
  expect_failures = [var.project]
}

run "allows_graph_application_permission_when_allowlisted" {
  command = plan
  variables {
    allowed_graph_application_permissions = ["User.Read.All"]
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name            = "worker"
          type            = "service_principal"
          environments    = ["dev", "prod"]
          api_permissions = [{ api = "MicrosoftGraph", application = ["User.Read.All"] }]
        },
      ]
    }
  }
}

run "assignment_required_on_application" {
  command = apply

  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name                = "api"
          type                = "application"
          environments        = ["prod"]
          assignment_required = true
          api                 = { app_roles = [{ value = "Todos.Admin", allowed_member_types = ["User"] }] }
        },
      ]
    }
  }

  assert {
    condition     = azuread_service_principal.this["api-prod"].app_role_assignment_required
    error_message = "assignment_required must be applied to the service principal."
  }
}

run "rejects_assignment_required_on_service_principal" {
  command = plan

  variables {
    project = {
      name        = "todos"
      code_owners = ["@contoso/todos-team"]
      owners      = ["alice@contoso.com"]
      applications = [
        {
          name                = "sync"
          type                = "service_principal"
          environments        = ["dev"]
          assignment_required = true
        },
      ]
    }
  }

  expect_failures = [var.project]
}
