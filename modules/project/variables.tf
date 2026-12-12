variable "project" {
  description = <<-EOT
    Project definition, normally yamldecode()d from projects/<name>/project.yaml.
    Every application gets one app registration + service principal per
    environment. The name prefix depends on how the identity is used:
      type = "application"       -> app-{project}-{application}-{environment}
      type = "service_principal" -> sp-{project}-{application}-{environment}
  EOT

  type = object({
    name        = string
    description = optional(string, "")
    code_owners = list(string)
    owners      = list(string)
    applications = list(object({
      name         = string
      type         = string
      description  = optional(string, "")
      environments = list(string)
      federated_credentials = optional(list(object({
        repository = string
      })), [])
      credential = optional(object({
        type            = string           # client_secret | certificate
        rotation_days   = optional(number) # client_secret only, default 180
        validity_months = optional(number) # certificate only, default 12
        key_vaults      = map(string)      # environment => Key Vault resource ID
      }))

      # ---- sign-in / API settings (type = "application" only) ----
      sign_in_audience        = optional(string, "AzureADMyOrg")
      assignment_required     = optional(bool, false) # only principals assigned (outside this repo) get tokens
      group_membership_claims = optional(list(string), [])
      optional_claims = optional(object({
        id_token     = optional(list(string), [])
        access_token = optional(list(string), [])
      }))
      web = optional(object({
        redirect_uris = optional(map(list(string)), {}) # environment => URIs
        logout_urls   = optional(map(string), {})       # environment => URL
        implicit_grant = optional(object({
          id_token     = optional(list(string), []) # environments where enabled
          access_token = optional(list(string), [])
        }), {})
      }))
      spa = optional(object({
        redirect_uris = optional(map(list(string)), {})
      }))
      public_client = optional(object({
        redirect_uris = optional(map(list(string)), {})
      }))
      api = optional(object({
        scopes = optional(list(object({
          value        = string
          display_name = optional(string)
          description  = optional(string)
          type         = optional(string, "User") # User | Admin (who may consent)
        })), [])
        app_roles = optional(list(object({
          value                = string
          display_name         = optional(string)
          description          = optional(string)
          allowed_member_types = optional(list(string), ["Application"])
        })), [])
      }))

      # ---- permissions this identity requests (both types) ----
      # api: a well-known name (MicrosoftGraph), a client ID, or a platform
      # API as app-{project}-{app}-{env} (the literal "{env}" placeholder).
      api_permissions = optional(list(object({
        api         = string
        delegated   = optional(list(string), [])
        application = optional(list(string), [])
      })), [])
    }))
  })

  # ---- project -------------------------------------------------------------

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,11}$", var.project.name))
    error_message = "project.name must be 2-12 characters, lowercase letters and digits only, starting with a letter (hyphens are reserved as the naming separator)."
  }

  validation {
    condition     = length(var.project.description) <= 256
    error_message = "project.description must be at most 256 characters."
  }

  validation {
    condition     = length(var.project.code_owners) > 0
    error_message = "project.code_owners must list at least one GitHub team (@org/team) or user (@user)."
  }

  validation {
    condition = alltrue([
      for owner in var.project.code_owners : can(regex("^@[A-Za-z0-9](?:[A-Za-z0-9-]*)(?:/[A-Za-z0-9][A-Za-z0-9._-]*)?$", owner))
    ])
    error_message = "project.code_owners entries must look like @org/team or @user."
  }

  validation {
    condition     = length(var.project.code_owners) == length(distinct(var.project.code_owners))
    error_message = "project.code_owners contains duplicates."
  }

  validation {
    condition     = length(var.project.owners) > 0
    error_message = "project.owners must list at least one Entra ID user principal name; they become owners of every app registration."
  }

  validation {
    condition = alltrue([
      for owner in var.project.owners : can(regex("^[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$", owner))
    ])
    error_message = "project.owners entries must be user principal names (user@domain)."
  }

  validation {
    condition     = length(var.project.owners) == length(distinct([for o in var.project.owners : lower(o)]))
    error_message = "project.owners contains duplicates."
  }

  # ---- applications --------------------------------------------------------

  validation {
    condition     = length(var.project.applications) > 0
    error_message = "project.applications must contain at least one application."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : can(regex("^[a-z][a-z0-9]{1,15}$", app.name))
    ])
    error_message = "Application names must be 2-16 characters, lowercase letters and digits only, starting with a letter."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : contains(["application", "service_principal"], app.type)
    ])
    error_message = "Application type must be 'application' (named app-...) or 'service_principal' (named sp-...)."
  }

  validation {
    condition     = length(var.project.applications) == length(distinct([for app in var.project.applications : app.name]))
    error_message = "Application names must be unique within a project."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : length(app.description) <= 256
    ])
    error_message = "Application descriptions must be at most 256 characters."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : length(app.environments) > 0
    ])
    error_message = "Every application must target at least one environment."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for env in app.environments : contains(["dev", "test", "prod"], env)
      ]
    ]))
    error_message = "Environments must be one of: dev, test, prod."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : length(app.environments) == length(distinct(app.environments))
    ])
    error_message = "An application must not list the same environment twice."
  }

  # ---- federated credentials ----------------------------------------------

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for fc in app.federated_credentials : can(regex("^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9_.-]{1,100}$", fc.repository))
      ]
    ]))
    error_message = "federated_credentials[].repository must be in the form <org>/<repository>."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for fc in app.federated_credentials : contains(
          [for org in var.allowed_github_organizations : lower(org)],
          lower(split("/", fc.repository)[0])
        )
      ]
    ]))
    error_message = "federated_credentials[].repository must belong to one of the allowed GitHub organizations."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : length(app.federated_credentials) == length(distinct([for fc in app.federated_credentials : lower(fc.repository)]))
    ])
    error_message = "An application must not list the same federated repository twice."
  }

  validation {
    # A federated identity is a workload identity used as a service principal,
    # so it must carry the sp- prefix.
    condition = alltrue([
      for app in var.project.applications : length(app.federated_credentials) == 0 || app.type == "service_principal"
    ])
    error_message = "federated_credentials are only allowed on identities with type = \"service_principal\" (named sp-{project}-{app}-{env})."
  }

  validation {
    # Entra ID allows at most 20 federated credentials per app registration.
    condition = alltrue([
      for app in var.project.applications : length(app.federated_credentials) <= 20
    ])
    error_message = "An application can have at most 20 federated credentials per environment."
  }

  # ---- credentials (client secret / certificate) -> Key Vault --------------

  validation {
    condition = alltrue([
      for app in var.project.applications : app.credential == null ? true : contains(["client_secret", "certificate"], app.credential.type)
    ])
    error_message = "credential.type must be 'client_secret' or 'certificate'."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : app.credential == null ? true : (
        app.credential.rotation_days == null ? true : (
          app.credential.type == "client_secret" && app.credential.rotation_days >= 30 && app.credential.rotation_days <= 365
        )
      )
    ])
    error_message = "credential.rotation_days is only valid for type 'client_secret' and must be between 30 and 365."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : app.credential == null ? true : (
        app.credential.validity_months == null ? true : (
          app.credential.type == "certificate" && app.credential.validity_months >= 2 && app.credential.validity_months <= 24 && floor(app.credential.validity_months) == app.credential.validity_months
        )
      )
    ])
    error_message = "credential.validity_months is only valid for type 'certificate' and must be a whole number between 2 and 24."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : app.credential == null ? true : (
        toset(keys(app.credential.key_vaults)) == toset(app.environments)
      )
    ])
    error_message = "credential.key_vaults must contain exactly one Key Vault per environment of the application (keys: the application's environments)."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : app.credential == null ? [true] : [
        for id in values(app.credential.key_vaults) :
        can(regex("^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[A-Za-z0-9._()-]{1,90}/providers/Microsoft\\.KeyVault/vaults/[A-Za-z][A-Za-z0-9-]{1,22}[A-Za-z0-9]$", id))
      ]
    ]))
    error_message = "credential.key_vaults values must be Key Vault resource IDs (/subscriptions/<id>/resourceGroups/<rg>/providers/Microsoft.KeyVault/vaults/<name>)."
  }

  # ---- sign-in settings ----------------------------------------------------

  validation {
    condition = alltrue([
      for app in var.project.applications : app.type == "application" || (
        app.web == null && app.spa == null && app.public_client == null && app.api == null &&
        app.optional_claims == null && length(app.group_membership_claims) == 0 &&
        app.sign_in_audience == "AzureADMyOrg" && !app.assignment_required
      )
    ])
    error_message = "web, spa, public_client, api, optional_claims, group_membership_claims, sign_in_audience and assignment_required are only allowed on identities with type = \"application\"."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : contains(["AzureADMyOrg", "AzureADMultipleOrgs"], app.sign_in_audience)
    ])
    error_message = "sign_in_audience must be AzureADMyOrg or AzureADMultipleOrgs (personal Microsoft accounts are not supported)."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for env in concat(
          keys(try(app.web.redirect_uris, {})),
          keys(try(app.web.logout_urls, {})),
          try(app.web.implicit_grant.id_token, []),
          try(app.web.implicit_grant.access_token, []),
          keys(try(app.spa.redirect_uris, {})),
          keys(try(app.public_client.redirect_uris, {})),
        ) : contains(app.environments, env)
      ]
    ]))
    error_message = "Redirect URIs, logout URLs and implicit grant settings may only reference environments the application is deployed to."
  }

  validation {
    # web + spa: https only; http://localhost only in dev. No wildcards,
    # fragments or whitespace.
    condition = length(flatten([
      for app in var.project.applications : [
        for item in concat(
          flatten([for env, uris in try(app.web.redirect_uris, {}) : [for u in uris : { env = env, uri = u }]]),
          flatten([for env, uris in try(app.spa.redirect_uris, {}) : [for u in uris : { env = env, uri = u }]]),
          [for env, u in try(app.web.logout_urls, {}) : { env = env, uri = u }],
        ) : item.uri
        if !(length(item.uri) <= 256 && (
          can(regex("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/[^\\s*#]*$", item.uri)) ||
          (item.env == "dev" && can(regex("^http://(localhost|127\\.0\\.0\\.1)(:[0-9]{1,5})?/[^\\s*#]*$", item.uri)))
        ))
      ]
    ])) == 0
    error_message = "Invalid web/spa redirect or logout URI(s): ${join(", ", flatten([
      for app in var.project.applications : [
        for item in concat(
          flatten([for env, uris in try(app.web.redirect_uris, {}) : [for u in uris : { env = env, uri = u }]]),
          flatten([for env, uris in try(app.spa.redirect_uris, {}) : [for u in uris : { env = env, uri = u }]]),
          [for env, u in try(app.web.logout_urls, {}) : { env = env, uri = u }],
        ) : "${app.name}/${item.env}: ${item.uri}"
        if !(length(item.uri) <= 256 && (
          can(regex("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/[^\\s*#]*$", item.uri)) ||
          (item.env == "dev" && can(regex("^http://(localhost|127\\.0\\.0\\.1)(:[0-9]{1,5})?/[^\\s*#]*$", item.uri)))
        ))
      ]
    ]))}. Use https:// without wildcards or fragments; http://localhost is only allowed in dev."
  }

  validation {
    # public clients (desktop/mobile): https, loopback (MSAL desktop) or a
    # custom scheme such as msal<client-id>://auth.
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for env, uris in try(app.public_client.redirect_uris, {}) : [
          for u in uris : length(u) <= 256 && (
            can(regex("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?/[^\\s*#]*$", u)) ||
            can(regex("^http://(localhost|127\\.0\\.0\\.1)(:[0-9]{1,5})?/[^\\s*#]*$", u)) ||
            (!startswith(lower(u), "http") && can(regex("^[a-z][a-z0-9+.-]*://[^\\s*#]+$", u)))
          )
        ]
      ]
    ]))
    error_message = "public_client redirect URIs must be https://, http://localhost or a custom scheme (e.g. msal<client-id>://auth), without wildcards or fragments."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for uris in concat(
          values(try(app.web.redirect_uris, {})),
          values(try(app.spa.redirect_uris, {})),
          values(try(app.public_client.redirect_uris, {})),
        ) : length(uris) == length(distinct(uris)) && length(uris) > 0
      ]
    ]))
    error_message = "Redirect URI lists must be non-empty and must not contain duplicates."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : !contains(concat(
        try(app.web.implicit_grant.id_token, []),
        try(app.web.implicit_grant.access_token, []),
      ), "prod")
    ])
    error_message = "Implicit grant (web.implicit_grant) must never be enabled in prod; use the authorization code flow."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for c in app.group_membership_claims : contains(["SecurityGroup", "ApplicationGroup"], c)
      ]
    ]))
    error_message = "group_membership_claims may only contain SecurityGroup and/or ApplicationGroup ('All'/'DirectoryRole' cause token overage)."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for c in concat(try(app.optional_claims.id_token, []), try(app.optional_claims.access_token, [])) :
        can(regex("^[a-z][a-z_]{1,39}$", c))
      ]
    ]))
    error_message = "optional_claims entries must be claim names such as email, upn, groups, preferred_username."
  }

  # ---- exposed API (scopes / app roles) ------------------------------------

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for v in concat(
          [for s in try(app.api.scopes, []) : s.value],
          [for r in try(app.api.app_roles, []) : r.value],
        ) : can(regex("^[A-Za-z][A-Za-z0-9._-]{0,119}$", v))
      ]
    ]))
    error_message = "api scope and app role values must start with a letter and contain only letters, digits, '.', '_' or '-' (max 120)."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        length(try(app.api.scopes, [])) == length(distinct([for s in try(app.api.scopes, []) : s.value])),
        length(try(app.api.app_roles, [])) == length(distinct([for r in try(app.api.app_roles, []) : r.value])),
      ]
    ]))
    error_message = "api scope values and app role values must be unique within an application."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : concat(
        [for s in try(app.api.scopes, []) : contains(["User", "Admin"], s.type)],
        [for r in try(app.api.app_roles, []) : length(r.allowed_member_types) > 0 && alltrue([for t in r.allowed_member_types : contains(["User", "Application"], t)])],
      )
    ]))
    error_message = "api.scopes[].type must be User or Admin; api.app_roles[].allowed_member_types must be a non-empty subset of [User, Application]."
  }

  # ---- requested API permissions ---------------------------------------------

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for p in app.api_permissions : (
          can(regex("^[A-Z][A-Za-z0-9]{1,63}$", p.api)) ||
          can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", p.api)) ||
          can(regex("^app-[a-z][a-z0-9]{1,11}-[a-z][a-z0-9]{1,15}-\\{env\\}$", p.api))
        ) && length(p.delegated) + length(p.application) > 0
      ]
    ]))
    error_message = "api_permissions[].api must be a well-known API name (MicrosoftGraph), a client ID, or a platform API written as app-{project}-{app}-{env} with the literal {env} placeholder (so dev never calls prod); each entry needs delegated and/or application permissions."
  }

  validation {
    condition = alltrue([
      for app in var.project.applications : length(app.api_permissions) == length(distinct([for p in app.api_permissions : lower(p.api)]))
    ])
    error_message = "An application must list each API only once in api_permissions."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for p in app.api_permissions : length(p.delegated) == 0 || app.type == "application"
      ]
    ]))
    error_message = "Delegated permissions require a signed-in user and are only allowed on identities with type = \"application\"."
  }

  validation {
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for p in app.api_permissions : (
          contains(["MicrosoftGraph", "00000003-0000-0000-c000-000000000000"], p.api) ? (
            alltrue([for s in p.delegated : contains(var.allowed_graph_delegated_scopes, s)]) &&
            alltrue([for r in p.application : contains(var.allowed_graph_application_permissions, r)])
          ) : true
        )
      ]
    ]))
    error_message = "Microsoft Graph permissions must be on the platform allowlist. Delegated allowed: ${join(", ", var.allowed_graph_delegated_scopes)}. Application allowed: ${length(var.allowed_graph_application_permissions) == 0 ? "none" : join(", ", var.allowed_graph_application_permissions)}. Ask the platform team to extend the allowlist."
  }

  validation {
    # References to an API in the same project are resolved without a lookup,
    # so they are fully validated here.
    condition = alltrue(flatten([
      for app in var.project.applications : [
        for p in app.api_permissions : (
          startswith(p.api, "app-${var.project.name}-") ? (
            length([
              for target in var.project.applications : target
              if "app-${var.project.name}-${target.name}-{env}" == p.api &&
              target.type == "application" &&
              alltrue([for e in app.environments : contains(target.environments, e)]) &&
              alltrue([for s in p.delegated : contains([for x in try(target.api.scopes, []) : x.value], s)]) &&
              alltrue([for r in p.application : contains([for x in try(target.api.app_roles, []) : x.value if contains(x.allowed_member_types, "Application")], r)])
            ]) == 1
          ) : true
        )
      ]
    ]))
    error_message = "api_permissions referencing an API in this project must name an application of type 'application' that is deployed to every environment of the caller and exposes the requested scopes / app roles (app roles must allow member type Application)."
  }
}

variable "codeowners" {
  description = "Owners listed for /projects/<name>/ in .github/CODEOWNERS (null when the entry is missing)."
  type        = list(string)
  default     = null

  validation {
    condition     = var.codeowners != null
    error_message = "No CODEOWNERS entry for /projects/${var.project.name}/. Add '/projects/${var.project.name}/ ${join(" ", var.project.code_owners)}' to .github/CODEOWNERS."
  }

  validation {
    condition     = sort(distinct(var.codeowners == null ? [] : var.codeowners)) == sort(var.project.code_owners)
    error_message = "CODEOWNERS entry for /projects/${var.project.name}/ (${join(" ", var.codeowners == null ? [] : var.codeowners)}) does not match project.code_owners (${join(" ", var.project.code_owners)})."
  }
}

variable "allowed_github_organizations" {
  description = "GitHub organizations whose repositories may be trusted through federated credentials."
  type        = list(string)

  validation {
    condition     = length(var.allowed_github_organizations) > 0
    error_message = "allowed_github_organizations must not be empty."
  }
}

variable "allowed_graph_delegated_scopes" {
  description = "Microsoft Graph delegated scopes projects may request without platform review."
  type        = list(string)
  default     = ["openid", "profile", "email", "offline_access", "User.Read"]
}

variable "allowed_graph_application_permissions" {
  description = "Microsoft Graph application permissions projects may request. Empty by default: these grant tenant-wide access and need admin consent."
  type        = list(string)
  default     = []
}
