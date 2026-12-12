locals {
  project = var.project.name

  name_prefix = {
    application       = "app"
    service_principal = "sp"
  }

  # One instance per application x environment.
  instances = {
    for instance in flatten([
      for app in var.project.applications : [
        for env in app.environments : {
          key          = "${app.name}-${env}"
          application  = app.name
          type         = app.type
          description  = app.description
          environment  = env
          display_name = "${local.name_prefix[app.type]}-${local.project}-${app.name}-${env}"
          repositories = [for fc in app.federated_credentials : fc.repository]
          credential = app.credential == null ? null : {
            type            = app.credential.type
            rotation_days   = coalesce(app.credential.rotation_days, 180)
            validity_months = coalesce(app.credential.validity_months, 12)
            key_vault_id    = app.credential.key_vaults[env]
          }

          # Sign-in settings resolved for this environment.
          sign_in_audience        = app.sign_in_audience
          group_membership_claims = app.group_membership_claims
          optional_claims         = app.optional_claims
          web = app.web == null ? null : {
            redirect_uris         = lookup(app.web.redirect_uris, env, [])
            logout_url            = lookup(app.web.logout_urls, env, null)
            id_token_issuance     = contains(app.web.implicit_grant.id_token, env)
            access_token_issuance = contains(app.web.implicit_grant.access_token, env)
          }
          spa_redirect_uris           = app.spa == null ? null : lookup(app.spa.redirect_uris, env, [])
          public_client_redirect_uris = app.public_client == null ? null : lookup(app.public_client.redirect_uris, env, [])
          api                         = app.api
          assignment_required         = app.assignment_required

          # "{env}" is replaced so that dev identities only call dev APIs.
          api_permissions = [
            for p in app.api_permissions : {
              api         = replace(p.api, "{env}", env)
              delegated   = p.delegated
              application = p.application
            }
          ]
        }
      ]
    ]) : instance.key => instance
  }

  # GitHub OIDC trust: a workflow job in <repository> running in the GitHub
  # environment named exactly like the Entra environment (dev/test/prod).
  # Branch/PR subjects are intentionally not supported so that GitHub
  # environment protection rules always gate token issuance.
  federated_credentials = {
    for fc in flatten([
      for key, instance in local.instances : [
        for repository in instance.repositories : {
          key          = "${key}/${lower(repository)}"
          instance     = key
          repository   = repository
          environment  = instance.environment
          display_name = "github-${replace(lower(repository), "/[^a-z0-9-]/", "-")}-${instance.environment}"
        }
      ]
    ]) : fc.key => fc
  }

  tags = ["managed-by:terraform", "project:${local.project}"]
}

data "azuread_client_config" "current" {}

# Fails the plan if any owner does not exist in the tenant.
data "azuread_users" "owners" {
  user_principal_names = var.project.owners
}

locals {
  # The pipeline identity must stay an owner: it only holds
  # Application.ReadWrite.OwnedBy.
  owner_object_ids = distinct(concat(
    data.azuread_users.owners.object_ids,
    [data.azuread_client_config.current.object_id],
  ))
}

resource "azuread_application" "this" {
  for_each = local.instances

  display_name            = each.value.display_name
  description             = coalesce(each.value.description, "${each.value.application} (${each.value.environment}) for project ${local.project}")
  sign_in_audience        = each.value.sign_in_audience
  owners                  = local.owner_object_ids
  prevent_duplicate_names = true
  notes                   = "Managed by Terraform (projects/${local.project}/project.yaml). Manual changes will be reverted."
  group_membership_claims = length(each.value.group_membership_claims) > 0 ? each.value.group_membership_claims : null

  tags = concat(local.tags, [
    "application:${each.value.application}",
    "environment:${each.value.environment}",
    "type:${each.value.type}",
  ])

  dynamic "web" {
    for_each = each.value.web == null ? [] : [each.value.web]

    content {
      redirect_uris = web.value.redirect_uris
      logout_url    = web.value.logout_url

      implicit_grant {
        id_token_issuance_enabled     = web.value.id_token_issuance
        access_token_issuance_enabled = web.value.access_token_issuance
      }
    }
  }

  dynamic "single_page_application" {
    for_each = each.value.spa_redirect_uris == null ? [] : [each.value.spa_redirect_uris]

    content {
      redirect_uris = single_page_application.value
    }
  }

  dynamic "public_client" {
    for_each = each.value.public_client_redirect_uris == null ? [] : [each.value.public_client_redirect_uris]

    content {
      redirect_uris = public_client.value
    }
  }

  # Scope and app role IDs are deterministic (uuidv5 of identity name + value),
  # so they are stable across applies and computable by callers in the same
  # project without a lookup.
  dynamic "api" {
    for_each = each.value.api == null ? [] : [each.value.api]

    content {
      requested_access_token_version = 2

      dynamic "oauth2_permission_scope" {
        for_each = api.value.scopes

        content {
          id                         = uuidv5("url", "https://entra-platform/${each.value.display_name}/scope/${oauth2_permission_scope.value.value}")
          value                      = oauth2_permission_scope.value.value
          type                       = oauth2_permission_scope.value.type
          enabled                    = true
          admin_consent_display_name = coalesce(oauth2_permission_scope.value.display_name, oauth2_permission_scope.value.value)
          admin_consent_description  = coalesce(oauth2_permission_scope.value.description, oauth2_permission_scope.value.display_name, "Access ${oauth2_permission_scope.value.value}")
          user_consent_display_name  = oauth2_permission_scope.value.type == "User" ? coalesce(oauth2_permission_scope.value.display_name, oauth2_permission_scope.value.value) : null
          user_consent_description   = oauth2_permission_scope.value.type == "User" ? coalesce(oauth2_permission_scope.value.description, oauth2_permission_scope.value.display_name, "Access ${oauth2_permission_scope.value.value}") : null
        }
      }
    }
  }

  dynamic "app_role" {
    for_each = try(each.value.api.app_roles, [])

    content {
      id                   = uuidv5("url", "https://entra-platform/${each.value.display_name}/role/${app_role.value.value}")
      value                = app_role.value.value
      display_name         = coalesce(app_role.value.display_name, app_role.value.value)
      description          = coalesce(app_role.value.description, app_role.value.display_name, app_role.value.value)
      allowed_member_types = app_role.value.allowed_member_types
      enabled              = true
    }
  }

  dynamic "optional_claims" {
    for_each = each.value.optional_claims == null ? [] : [each.value.optional_claims]

    content {
      dynamic "id_token" {
        for_each = optional_claims.value.id_token

        content {
          name = id_token.value
        }
      }

      dynamic "access_token" {
        for_each = optional_claims.value.access_token

        content {
          name = access_token.value
        }
      }
    }
  }

  lifecycle {
    # Managed by azuread_application_identifier_uri / azuread_application_api_access.
    ignore_changes = [identifier_uris, required_resource_access]
  }
}

# ---------------------------------------------------------------------------
# Exposed API: identifier URI api://{client_id}. This is always accepted by
# the tenant's app management policy, unlike free-form URIs.
# ---------------------------------------------------------------------------

resource "azuread_application_identifier_uri" "this" {
  for_each = { for key, instance in local.instances : key => instance if instance.api != null }

  application_id = azuread_application.this[each.key].id
  identifier_uri = "api://${azuread_application.this[each.key].client_id}"
}

# ---------------------------------------------------------------------------
# Requested API permissions (required_resource_access).
#
# This only *requests* permissions. Admin consent / app role assignment is
# granted out-of-band by the owner of the target API, like Key Vault access.
# ---------------------------------------------------------------------------

locals {
  guid_regex = "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"

  api_access = {
    for entry in flatten([
      for key, instance in local.instances : [
        for p in instance.api_permissions : {
          key         = "${key}/${p.api}"
          instance    = key
          api         = p.api
          same_proj   = startswith(p.api, "app-${local.project}-")
          target_key  = startswith(p.api, "app-${local.project}-") ? "${trimsuffix(trimprefix(p.api, "app-${local.project}-"), "-${instance.environment}")}-${instance.environment}" : null
          delegated   = p.delegated
          application = p.application
        }
      ]
    ]) : entry.key => entry
  }

  # APIs outside this project are looked up in the tenant. A platform API in
  # another project must already exist (apply that project first).
  external_apis = toset([for entry in values(local.api_access) : entry.api if !entry.same_proj])
}

data "azuread_application_published_app_ids" "well_known" {}

data "azuread_service_principal" "api" {
  for_each = local.external_apis

  client_id    = can(regex(local.guid_regex, each.key)) ? each.key : try(data.azuread_application_published_app_ids.well_known.result[each.key], null)
  display_name = startswith(each.key, "app-") ? each.key : null

  lifecycle {
    precondition {
      condition     = can(regex(local.guid_regex, each.key)) || startswith(each.key, "app-") || can(data.azuread_application_published_app_ids.well_known.result[each.key])
      error_message = "api_permissions: '${each.key}' is not a well-known API name (e.g. MicrosoftGraph), a client ID or a platform API name."
    }
  }
}

resource "azuread_application_api_access" "this" {
  for_each = local.api_access

  application_id = azuread_application.this[each.value.instance].id
  api_client_id = (
    each.value.same_proj
    ? try(azuread_application.this[each.value.target_key].client_id, null)
    : try(data.azuread_service_principal.api[each.value.api].client_id, null)
  )

  scope_ids = length(each.value.delegated) == 0 ? null : [
    for s in each.value.delegated : (
      each.value.same_proj
      ? uuidv5("url", "https://entra-platform/${each.value.api}/scope/${s}")
      : try(data.azuread_service_principal.api[each.value.api].oauth2_permission_scope_ids[s], null)
    )
  ]

  role_ids = length(each.value.application) == 0 ? null : [
    for r in each.value.application : (
      each.value.same_proj
      ? uuidv5("url", "https://entra-platform/${each.value.api}/role/${r}")
      : try(data.azuread_service_principal.api[each.value.api].app_role_ids[r], null)
    )
  ]

  lifecycle {
    precondition {
      condition = each.value.same_proj || (
        alltrue([for s in each.value.delegated : contains(keys(try(data.azuread_service_principal.api[each.value.api].oauth2_permission_scope_ids, {})), s)]) &&
        alltrue([for r in each.value.application : contains(keys(try(data.azuread_service_principal.api[each.value.api].app_role_ids, {})), r)])
      )
      error_message = "${each.value.instance}: ${each.value.api} does not expose all requested permissions (delegated: ${join(", ", each.value.delegated)}; application: ${join(", ", each.value.application)})."
    }
  }
}

resource "azuread_service_principal" "this" {
  for_each = local.instances

  client_id                    = azuread_application.this[each.key].client_id
  owners                       = local.owner_object_ids
  app_role_assignment_required = each.value.assignment_required

  tags = concat(local.tags, [
    "application:${each.value.application}",
    "environment:${each.value.environment}",
    "type:${each.value.type}",
  ])
}

resource "azuread_application_federated_identity_credential" "github" {
  for_each = local.federated_credentials

  application_id = azuread_application.this[each.value.instance].id
  display_name   = each.value.display_name
  description    = "GitHub Actions: ${each.value.repository} environment ${each.value.environment}"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://token.actions.githubusercontent.com"
  subject        = "repo:${each.value.repository}:environment:${each.value.environment}"
}

# ---------------------------------------------------------------------------
# Credentials written to the project's Key Vault: either a client secret or a
# certificate. Works for both identity types.
#
# Access to the vaults is NOT granted here: the owners of each vault grant the
# platform pipeline identities access (see README), and grant the consuming
# workloads read access.
# ---------------------------------------------------------------------------

locals {
  secret_instances = {
    for key, instance in local.instances : key => instance
    if instance.credential != null && try(instance.credential.type, "") == "client_secret"
  }

  certificate_instances = {
    for key, instance in local.instances : key => instance
    if instance.credential != null && try(instance.credential.type, "") == "certificate"
  }

  # Grace period after the next secret rotation before the old secret expires,
  # so a missed apply does not break the consumer immediately.
  secret_grace_period_days = 30

  # Key Vault renews certificates this many days before they expire; the next
  # apply registers the renewed certificate with Entra ID.
  certificate_renew_days_before_expiry = 30

  credential_tags = {
    for key, instance in local.instances : key => {
      managed-by  = "terraform"
      project     = local.project
      application = instance.application
      environment = instance.environment
      identity    = instance.display_name
      client-id   = azuread_application.this[key].client_id
      tenant-id   = data.azuread_client_config.current.tenant_id
    } if instance.credential != null
  }
}

# ---- client secret ---------------------------------------------------------

resource "time_rotating" "client_secret" {
  for_each = local.secret_instances

  rotation_days = each.value.credential.rotation_days
}

resource "azuread_application_password" "this" {
  for_each = local.secret_instances

  application_id = azuread_application.this[each.key].id
  display_name   = "terraform-${formatdate("YYYY-MM-DD", time_rotating.client_secret[each.key].rfc3339)}"
  end_date = timeadd(
    time_rotating.client_secret[each.key].rotation_rfc3339,
    "${local.secret_grace_period_days * 24}h",
  )

  rotate_when_changed = {
    rotation = time_rotating.client_secret[each.key].id
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "azurerm_key_vault_secret" "client_secret" {
  for_each = local.secret_instances

  name            = "${each.value.display_name}-client-secret"
  key_vault_id    = each.value.credential.key_vault_id
  value           = azuread_application_password.this[each.key].value
  content_type    = "client-secret"
  expiration_date = azuread_application_password.this[each.key].end_date
  tags            = local.credential_tags[each.key]
}

# ---- certificate -----------------------------------------------------------
#
# The key pair is generated inside Key Vault, so the private key never passes
# through Terraform or its state; only the public certificate is uploaded to
# the app registration. Key Vault auto-renews before expiry and the next apply
# (the weekly scheduled run) replaces the key credential in Entra ID.

resource "azurerm_key_vault_certificate" "this" {
  for_each = local.certificate_instances

  name         = "${each.value.display_name}-cert"
  key_vault_id = each.value.credential.key_vault_id
  tags         = local.credential_tags[each.key]

  certificate_policy {
    issuer_parameters {
      name = "Self"
    }

    key_properties {
      exportable = true # the workload loads the PFX from Key Vault
      key_type   = "RSA"
      key_size   = 3072
      reuse_key  = false
    }

    secret_properties {
      content_type = "application/x-pkcs12"
    }

    lifetime_action {
      action {
        action_type = "AutoRenew"
      }

      trigger {
        days_before_expiry = local.certificate_renew_days_before_expiry
      }
    }

    x509_certificate_properties {
      subject            = "CN=${each.value.display_name}"
      validity_in_months = each.value.credential.validity_months
      key_usage          = ["digitalSignature", "keyEncipherment"]
      extended_key_usage = ["1.3.6.1.5.5.7.3.2"] # client authentication
    }
  }
}

resource "azuread_application_certificate" "this" {
  for_each = local.certificate_instances

  application_id = azuread_application.this[each.key].id
  type           = "AsymmetricX509Cert"
  encoding       = "hex"
  value          = azurerm_key_vault_certificate.this[each.key].certificate_data
  start_date     = azurerm_key_vault_certificate.this[each.key].certificate_attribute[0].not_before
  end_date       = azurerm_key_vault_certificate.this[each.key].certificate_attribute[0].expires

  lifecycle {
    create_before_destroy = true
  }
}
