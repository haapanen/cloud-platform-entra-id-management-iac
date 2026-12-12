# Repository-level validation: project discovery, CODEOWNERS consistency.
# Run: terraform -chdir=platform init -backend=false && terraform -chdir=platform test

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
      }
    }
  }
}

mock_provider "azurerm" {}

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
  platform_codeowner           = "@contoso/platform-team"
}

# The real projects/ and .github/CODEOWNERS in this repository must be valid.
run "repository_is_valid" {
  command = plan

  assert {
    condition     = contains(keys(module.project), "todos")
    error_message = "projects/todos was not discovered."
  }
}

run "fixture_valid_project" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/valid/projects"
    codeowners_file = "tests/fixtures/valid/CODEOWNERS"
  }

  assert {
    condition     = module.project["demo"].applications["api-dev"].display_name == "sp-demo-api-dev"
    error_message = "Unexpected identity name."
  }
}

run "rejects_name_not_matching_directory" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/renamed/projects"
    codeowners_file = "tests/fixtures/renamed/CODEOWNERS"
  }

  expect_failures = [terraform_data.project_validation]
}

run "rejects_unknown_yaml_keys" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/typo/projects"
    codeowners_file = "tests/fixtures/typo/CODEOWNERS"
  }

  expect_failures = [terraform_data.project_validation]
}

run "rejects_missing_platform_ownership" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/valid/projects"
    codeowners_file = "tests/fixtures/missing_platform/CODEOWNERS"
  }

  expect_failures = [terraform_data.codeowners_platform]
}

run "rejects_default_rule_not_first" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/valid/projects"
    codeowners_file = "tests/fixtures/default_not_first/CODEOWNERS"
  }

  expect_failures = [terraform_data.codeowners_platform, terraform_data.project_validation]
}

run "rejects_subpath_override" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/valid/projects"
    codeowners_file = "tests/fixtures/subpath/CODEOWNERS"
  }

  expect_failures = [terraform_data.project_validation]
}

run "rejects_broad_rule_after_project" {
  command = plan

  variables {
    projects_dir    = "tests/fixtures/valid/projects"
    codeowners_file = "tests/fixtures/broad_after/CODEOWNERS"
  }

  expect_failures = [terraform_data.project_validation]
}
