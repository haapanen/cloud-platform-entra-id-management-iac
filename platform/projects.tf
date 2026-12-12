# ---------------------------------------------------------------------------
# Project discovery: projects/<name>/project.yaml
# ---------------------------------------------------------------------------

locals {
  project_files = fileset("${path.root}/${var.projects_dir}", "*/project.yaml")

  projects = {
    for f in local.project_files :
    dirname(f) => yamldecode(file("${path.root}/${var.projects_dir}/${f}"))
  }

  # Unknown keys would otherwise be silently dropped by type conversion, so a
  # typo like "owner:" or "enviroments:" must fail loudly.
  allowed_keys = {
    project = ["name", "description", "code_owners", "owners", "applications"]
    application = [
      "name", "type", "description", "environments", "federated_credentials", "credential",
      "sign_in_audience", "group_membership_claims", "optional_claims", "web", "spa", "public_client",
      "api", "api_permissions", "assignment_required",
    ]
    federated_credential = ["repository"]
    credential           = ["type", "rotation_days", "validity_months", "key_vaults"]
    optional_claims      = ["id_token", "access_token"]
    web                  = ["redirect_uris", "logout_urls", "implicit_grant"]
    implicit_grant       = ["id_token", "access_token"]
    spa                  = ["redirect_uris"]
    public_client        = ["redirect_uris"]
    api                  = ["scopes", "app_roles"]
    scope                = ["value", "display_name", "description", "type"]
    app_role             = ["value", "display_name", "description", "allowed_member_types"]
    api_permission       = ["api", "delegated", "application"]
  }

  unknown_keys = {
    for dir, p in local.projects : dir => concat(
      tolist(setsubtract(keys(p), local.allowed_keys.project)),
      flatten([
        for i, app in try(p.applications, []) : concat(
          [for k in setsubtract(keys(app), local.allowed_keys.application) : "applications[${i}].${k}"],
          flatten([
            for j, fc in try(app.federated_credentials, []) : [
              for k in setsubtract(keys(fc), local.allowed_keys.federated_credential) : "applications[${i}].federated_credentials[${j}].${k}"
            ]
          ]),
          # Nested objects (null-safe: a missing block has no keys).
          flatten([
            for block in ["credential", "optional_claims", "web", "spa", "public_client", "api"] : [
              for k in setsubtract(try(keys(app[block]), []), local.allowed_keys[block]) : "applications[${i}].${block}.${k}"
            ]
          ]),
          [for k in setsubtract(try(keys(app.web.implicit_grant), []), local.allowed_keys.implicit_grant) : "applications[${i}].web.implicit_grant.${k}"],
          flatten([
            for list_name, allowed in { scopes = "scope", app_roles = "app_role" } : [
              for j, item in try(app.api[list_name], []) : [
                for k in setsubtract(keys(item), local.allowed_keys[allowed]) : "applications[${i}].api.${list_name}[${j}].${k}"
              ]
            ]
          ]),
          flatten([
            for j, item in try(app.api_permissions, []) : [
              for k in setsubtract(keys(item), local.allowed_keys.api_permission) : "applications[${i}].api_permissions[${j}].${k}"
            ]
          ]),
        )
      ])
    )
  }
}

# ---------------------------------------------------------------------------
# CODEOWNERS parsing
#
# GitHub applies the *last* matching rule. Each rule is kept with its line
# position so precedence can be validated.
# ---------------------------------------------------------------------------

locals {
  codeowners_rules = [
    for idx, raw in split("\n", file("${path.root}/${var.codeowners_file}")) : {
      index   = idx
      pattern = regexall("\\S+", trimspace(split("#", raw)[0]))[0]
      owners  = slice(regexall("\\S+", trimspace(split("#", raw)[0])), 1, length(regexall("\\S+", trimspace(split("#", raw)[0]))))
    }
    if length(regexall("\\S+", trimspace(split("#", raw)[0]))) > 0
  ]

  # pattern => last rule with that pattern
  codeowners = {
    for pattern, rules in { for r in local.codeowners_rules : r.pattern => r... } :
    pattern => rules[length(rules) - 1]
  }

  # Patterns that also match a project directory and would override a
  # project's entry if they appeared after it.
  broad_patterns = ["*", "**", "/**", "/*", "/projects/", "/projects/**", "projects/", "projects/**"]

  last_broad_rule_index = max(concat([-1], [for r in local.codeowners_rules : r.index if contains(local.broad_patterns, r.pattern)])...)

  # Everything that is not a project must be owned by the platform team.
  platform_patterns = ["*", "/.github/", "/bootstrap/", "/platform/", "/modules/"]
}

# ---------------------------------------------------------------------------
# Structural validation (hard failures at plan time)
# ---------------------------------------------------------------------------

resource "terraform_data" "codeowners_platform" {
  input = { for p in local.platform_patterns : p => try(local.codeowners[p].owners, null) }

  lifecycle {
    precondition {
      condition = alltrue([
        for p in local.platform_patterns : contains(try(local.codeowners[p].owners, []), var.platform_codeowner)
      ])
      error_message = "CODEOWNERS must assign ${var.platform_codeowner} to: ${join(", ", local.platform_patterns)}. Missing for: ${join(", ", [for p in local.platform_patterns : p if !contains(try(local.codeowners[p].owners, []), var.platform_codeowner)])}."
    }

    precondition {
      condition     = try(local.codeowners_rules[0].pattern, "") == "*"
      error_message = "The first CODEOWNERS rule must be the '*' default rule so that later, more specific rules take precedence."
    }
  }
}

resource "terraform_data" "project_validation" {
  for_each = local.projects

  input = {
    name       = try(each.value.name, null)
    codeowners = try(local.codeowners["/projects/${each.key}/"].owners, null)
  }

  lifecycle {
    precondition {
      condition     = try(each.value.name, null) == each.key
      error_message = "projects/${each.key}/project.yaml: 'name' must equal the directory name '${each.key}'."
    }

    precondition {
      condition     = length(local.unknown_keys[each.key]) == 0
      error_message = "projects/${each.key}/project.yaml: unknown keys: ${join(", ", local.unknown_keys[each.key])}."
    }

    precondition {
      condition     = try(local.codeowners["/projects/${each.key}/"].index, -1) > local.last_broad_rule_index
      error_message = "CODEOWNERS: '/projects/${each.key}/' must exist and appear after any broader rule (${join(", ", local.broad_patterns)}), otherwise it is overridden."
    }

    precondition {
      # Sub-path rules (e.g. /projects/x/foo.yaml @someone) would let someone
      # other than the project owners approve changes to the project.
      condition = length([
        for r in local.codeowners_rules : r
        if startswith(trimprefix(r.pattern, "/"), "projects/${each.key}") && r.pattern != "/projects/${each.key}/"
      ]) == 0
      error_message = "CODEOWNERS: only the exact pattern '/projects/${each.key}/' may reference this project."
    }

    precondition {
      condition     = !contains(try(each.value.code_owners, []), var.platform_codeowner) || length(try(each.value.code_owners, [])) > 1
      error_message = "projects/${each.key}/project.yaml: code_owners must include the project's own team, not only the platform team."
    }
  }
}

check "no_orphan_codeowners" {
  assert {
    condition = alltrue([
      for p in keys(local.codeowners) : contains(keys(local.projects), split("/", trimprefix(p, "/projects/"))[0])
      if startswith(p, "/projects/") && p != "/projects/"
    ])
    error_message = "CODEOWNERS contains /projects/<name>/ entries without a matching projects/<name>/project.yaml."
  }
}

# ---------------------------------------------------------------------------
# Project identities
# ---------------------------------------------------------------------------

module "project" {
  source   = "../modules/project"
  for_each = local.projects

  project                               = each.value
  codeowners                            = try(local.codeowners["/projects/${each.key}/"].owners, null)
  allowed_github_organizations          = var.allowed_github_organizations
  allowed_graph_delegated_scopes        = var.allowed_graph_delegated_scopes
  allowed_graph_application_permissions = var.allowed_graph_application_permissions

  depends_on = [terraform_data.codeowners_platform, terraform_data.project_validation]
}
