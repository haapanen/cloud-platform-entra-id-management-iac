# Entra ID management IaC

This repo uses Terraform to manage Entra ID **app registrations and service
principals** for many projects. Each project declares its identities in
`projects/<name>/project.yaml`. Names, ownership and trust are validated on
every pull request, and changes are applied by GitHub Actions through
**federated identity**. The pipeline uses no stored secrets.

```
bootstrap/        one-off, run by an admin: state storage, pipeline identities, GitHub config
platform/         root stack run by CI: discovers projects, validates CODEOWNERS
modules/project/  one project -> app registrations + SPs + federated creds + Key Vault secrets/certs
projects/<name>/  project.yaml, owned by the project team via CODEOWNERS
schemas/          JSON schema for editor autocompletion of project.yaml
.github/          CODEOWNERS + workflow
```

## Naming

| `type`              | Name                            | Use                                                             |
|---------------------|---------------------------------|-----------------------------------------------------------------|
| `service_principal` | `sp-{project}-{app}-{env}`      | Workload identity. Prefer federated credentials. A client secret or certificate in Key Vault is available for workloads that cannot federate. |
| `application`       | `app-{project}-{app}-{env}`     | Real application, such as a sign-in client. It may get a client secret or certificate in Key Vault. No federation. |

* `project`: 2-12 characters `[a-z0-9]`, starting with a letter. It must equal the directory name.
* `app`: 2-16 characters `[a-z0-9]`, starting with a letter. It must be unique within the project.
* `env`: `dev`, `test` or `prod`.

Names contain no hyphens, so every name splits into its parts in only one way.
Two projects cannot produce the same display name.
`prevent_duplicate_names` also guards against identities created outside this repo.

## project.yaml

Two complete examples live in [projects/todos](projects/todos/project.yaml) and
[projects/notes](projects/notes/project.yaml). A shortened version:

```yaml
name: todos
code_owners: ["@contoso/todos-team"]       # must equal the CODEOWNERS line
owners: [alice@contoso.com]                # Entra users; become owners of every identity
applications:
  - name: deploy                           # -> sp-todos-deploy-{env}
    type: service_principal
    environments: [dev, test, prod]
    federated_credentials:
      - repository: contoso/todos          # -> repo:contoso/todos:environment:<env>

  - name: api                              # -> app-todos-api-{env}, api://<client-id>
    type: application
    environments: [dev, test, prod]
    assignment_required: true              # only principals assigned a role get tokens
    api:
      scopes:
        - value: Todos.ReadWrite
          display_name: Read and write todos
      app_roles:
        - value: Todos.Admin
          allowed_member_types: [User]
        - value: Todos.Read.All
          allowed_member_types: [Application]

  - name: web                              # -> app-todos-web-{env}
    type: application
    environments: [dev, test, prod]
    spa:
      redirect_uris:
        dev:  [https://todos.dev.contoso.com/, http://localhost:5173/]
        prod: [https://todos.contoso.com/]
    api_permissions:
      - api: MicrosoftGraph
        delegated: [openid, profile, User.Read]
      - api: app-todos-api-{env}           # dev -> api-dev, prod -> api-prod
        delegated: [Todos.ReadWrite]
```

The `{env}` placeholder must be quoted inside a YAML flow list (`["app-todos-api-{env}"]`),
because `{` starts a mapping there. In block style (`- api: app-todos-api-{env}`) no quotes are needed.

The [JSON schema](schemas/project.schema.json) gives autocompletion and early
errors in editors that support `yaml-language-server`.

### Federated credentials

Each repository gets one credential per environment, with the subject
`repo:<org>/<repo>:environment:<env>`. The consuming workflow job must
therefore run in a GitHub environment named `dev`, `test` or `prod`. The
protection rules of that environment then decide who can get a token. Branch
and pull-request subjects are deliberately not supported. Only repositories in
`ALLOWED_GITHUB_ORGANIZATIONS` can be trusted.

### Credentials in Key Vault (client secret or certificate)

Either identity type can set `credential`, with `type` set to `client_secret`
or `certificate`. Each environment has its own vault, given in `key_vaults`.

**`client_secret`**:

* Terraform creates an application password and rotates it every `rotation_days` through `time_rotating`. The old password expires 30 days after its replacement is due.
* The password is written to the vault as `{name}-client-secret`, for example `app-notes-web-prod-client-secret`. Terraform sets its `expiration_date` and the `client-id` and `tenant-id` tags.
* The secret value is also stored in the Terraform state. The state container is reachable only by the two pipeline identities and the bootstrap operator, but treat it as sensitive.

**`certificate`**:

* Key Vault generates a self-signed RSA 3072 certificate named `{name}-cert`, for example `sp-notes-sync-prod-cert`. Its subject is `CN={name}` and it is valid for `validity_months`. The workload loads the PFX from Key Vault.
* The private key is created inside Key Vault and never passes through Terraform or the state. Only the public certificate is uploaded to the app registration, with the same start and end dates.
* Key Vault renews the certificate 30 days before it expires. The next apply, at the latest the weekly scheduled run, replaces the key credential in Entra ID.

Prefer `certificate` over `client_secret`. Prefer federated credentials over both.

**Vault access is not granted here.** The system that owns each vault must give
the pipeline identities these roles on the vault:

| Identity                     | Roles |
|------------------------------|-------|
| `sp-platform-entraiac-apply` | `Reader`, `Key Vault Secrets Officer`, `Key Vault Certificates Officer` |
| `sp-platform-entraiac-plan`  | `Reader`, `Key Vault Secrets User`, `Key Vault Certificate User` (refresh reads both) |

Grant only the roles for the credential types a vault actually holds.
The `Reader` role is needed because the azurerm provider looks up the vault URI
through Resource Manager. The same systems grant the consuming workloads read
access to the secret or certificate.

### Sign-in settings (`type: application` only)

| Key | Effect |
|---|---|
| `web.redirect_uris.<env>` | Redirect URIs for server-side web apps. |
| `web.logout_urls.<env>` | Front-channel sign-out URL. |
| `web.implicit_grant.id_token` / `access_token` | Lists the environments where implicit grant is enabled. Never prod. |
| `spa.redirect_uris.<env>` | Redirect URIs for single-page apps (auth code + PKCE). |
| `public_client.redirect_uris.<env>` | Desktop and mobile redirect URIs: `https://`, `http://localhost`, or a custom scheme such as `msal<client-id>://auth`. |
| `sign_in_audience` | `AzureADMyOrg` (default) or `AzureADMultipleOrgs`. Personal Microsoft accounts are not supported. |
| `group_membership_claims` | `SecurityGroup` and/or `ApplicationGroup`. `All` is rejected because of token overage. |
| `optional_claims.id_token` / `access_token` | Claim names, for example `email` or `preferred_username`. |

Redirect URIs are always defined per environment, so a prod app cannot point at a dev host.
Web and SPA URIs must use `https://`. `http://localhost` and `http://127.0.0.1` are allowed in `dev` only.
URIs cannot contain wildcards, fragments or whitespace. Every URI needs a path, at least a trailing `/`.
Each list must be non-empty and free of duplicates.

### Exposed API

An `api` block on an application does the following:

* It sets the identifier URI to `api://{client_id}`, which every tenant app management policy accepts, and sets the access token version to 2.
* `scopes` become delegated permissions. `type: User` lets users consent; `type: Admin` requires admin consent.
* `app_roles` become roles. `allowed_member_types` can include `User`, which covers users and groups, and `Application`.

Scope and role IDs are deterministic: `uuidv5(identity name + value)`. They stay stable across applies, and other identities in the same project can reference them without a lookup.

### Requested API permissions

`api_permissions` adds the permissions an identity requests (`required_resource_access`). Each entry names an `api` in one of these forms:

* A well-known name, such as `MicrosoftGraph`.
* A client ID.
* A platform API, written as `app-{project}-{app}-{env}` with the literal `{env}` placeholder. A dev identity can then only request permissions to the dev API.

The rules are:

* `delegated` permissions are allowed only on `type: application`, because they need a signed-in user. `application` permissions are allowed on both types.
* Microsoft Graph is restricted to the platform allowlists in [platform/variables.tf](platform/variables.tf). By default, delegated scopes are limited to `openid profile email offline_access User.Read`, and no application permissions are allowed.
* A same-project API must exist in every environment of the caller and must expose the requested scopes and roles. This is checked at validation time.
* An API in another project is looked up in the tenant, and the plan fails if a requested scope or role doesn't exist. The other project must therefore be applied first.

Requesting a permission does not grant it. Delegated consent is given by users or admins.
Application permissions, which are app role assignments to the calling service principal, are granted by an admin outside this repo.

### App roles and assignments

This repo defines app roles (`api.app_roles`) and can set
`assignment_required: true`, so that only principals that hold a role can get a
token for the API. It does **not** manage who holds a role. App role assignments,
to users, groups or other applications, are made outside this repo, for example
in the Entra admin center, through access packages, or with a separate admin
tool.

The reason is that Microsoft Graph allows app role assignments only with
`AppRoleAssignment.ReadWrite.All`. It has no owner-scoped variant, and it can
grant any app role, including Graph permissions, to any principal. Giving it to
the pipeline would make the apply identity close to tenant-admin equivalent.
Without it, the apply identity can modify only the app registrations it created.

## Validation

All rules fail `terraform plan`. They are also covered by `terraform test`, so
CI checks them before any credentials are used.

| Where | What |
|---|---|
| `modules/project/variables.tf` | Name formats, environments, uniqueness, owner UPN format, `type` values. Federation only on `service_principal`. Allowed GitHub orgs, 20 federated credentials at most per app. `credential.type` is `client_secret` or `certificate`. `rotation_days` (30-365) is allowed only for secrets and `validity_months` (2-24) only for certificates. One Key Vault per environment, valid vault IDs. Sign-in settings only on `application`. Redirect and logout URI rules, no implicit grant in prod, allowed group claims and optional claim names. Scope and role formats and uniqueness. `api_permissions` format with `{env}`, Graph allowlists, delegated permissions only on `application`, same-project scopes and roles must exist. CODEOWNERS entry equals `code_owners`. |
| `modules/project/main.tf` | Owners and external APIs must exist in the tenant. External APIs must expose the requested scopes and roles. |
| `platform/projects.tf` | `name` equals the directory name. No unknown YAML keys, so typos fail. `*` is the first CODEOWNERS rule. The platform team owns `/.github/ /bootstrap/ /platform/ /modules/`. Each project has exactly the `/projects/<name>/` rule, with no sub-path rules and no broader rule after it. A warning is raised for CODEOWNERS entries that have no project. |
| GitHub ruleset (bootstrap) | Code-owner review is required, along with green `validate` and `plan` checks, linear history, and no force-push. |

Together with the ruleset, this gives **code owner validation**:

* A project team can change only its own `projects/<name>/`.
* Only the platform team can change CODEOWNERS, so it controls who owns a project.
* Terraform refuses to plan a project whose declared `code_owners` differ from the rule GitHub actually enforces.

Run the checks locally:

```bash
terraform fmt -check -recursive
```

```bash
terraform -chdir=modules/project init -backend=false && terraform -chdir=modules/project test
```

```bash
terraform -chdir=platform init -backend=false && terraform -chdir=platform test
```

## Bootstrap (once, by an admin)

The bootstrap step creates the following:

* **State**: `rg-{platform}-tfstate`, plus a storage account with shared keys disabled, TLS 1.2, versioning and soft delete. It has a delete lock and `prevent_destroy`. The storage account contains a `tfstate` container.
* **Pipeline identities**: `sp-platform-entraiac-plan` and `sp-platform-entraiac-apply`. Each has a federated credential for the GitHub environment `entra-plan` or `entra-apply`, and Storage Blob Data Contributor on the container. Their Graph application permissions are admin-consented:
  * plan: `Application.Read.All`, `User.Read.All`
  * apply: `Application.ReadWrite.OwnedBy`, `Application.Read.All`, `User.Read.All`. The apply identity can modify only the apps it created. It can read other apps to resolve API permissions. It deliberately has no `AppRoleAssignment.ReadWrite.All`; see App roles and assignments.
* **GitHub**: the `entra-plan` environment and the `entra-apply` environment. `entra-apply` requires platform team review, does not allow self-review, and is limited to the default branch. Bootstrap also sets the `AZURE_CLIENT_ID` environment variables and the repository variables `AZURE_*`, `TFSTATE_*`, `PLATFORM_CODEOWNER` and `ALLOWED_GITHUB_ORGANIZATIONS`. Finally, it adds the default-branch ruleset.

Prerequisites:

* An Azure session with Owner on the subscription, or with Contributor and User Access Administrator.
* Privileged Role Administrator or Global Administrator in Entra ID, which is needed to grant the Graph application permissions.
* A `GITHUB_TOKEN` with admin on the repository and `read:org`.

```bash
cd bootstrap
cp terraform.tfvars.example terraform.tfvars   # edit
az login --tenant <tenant-id>
export GITHUB_TOKEN=$(gh auth token)
terraform init
terraform apply
```

Then move the bootstrap state into the new account:

```bash
cp backend.tf.example backend.tf
terraform init -migrate-state \
  -backend-config="resource_group_name=$(terraform output -raw tfstate_resource_group_name)" \
  -backend-config="storage_account_name=$(terraform output -raw tfstate_storage_account_name)" \
  -backend-config="container_name=$(terraform output -raw tfstate_container_name)"
```

Make sure `.github/CODEOWNERS` uses your platform team, which must match `PLATFORM_CODEOWNER`.

## Day-to-day

1. A project team opens a PR that adds or edits `projects/<name>/project.yaml`. Adding a new project also needs a `/projects/<name>/` line in CODEOWNERS, which the platform team approves.
2. The `validate` job runs fmt, validate and the tests. The `plan` job then plans with the read-only identity in `entra-plan`.
3. Code owners approve, and the PR is merged.
4. The `apply` job waits for approval on `entra-apply` and then applies with the OwnedBy identity.
5. A weekly scheduled apply rotates client secrets that are due, registers certificates that Key Vault has renewed, and reverts drift. It also needs approval.

### Importing existing identities

Apply cannot manage an existing app registration until
`sp-platform-entraiac-apply` is one of its owners, because of
`Application.ReadWrite.OwnedBy`. Add that owner first, then use an `import` block in `platform/`.

## Not in scope

This repo does not do the following:

* Create Azure RBAC role assignments for project identities on subscriptions, resource groups or Key Vaults. The systems that own those resources assign that access.
* Assign app roles to users, groups or applications.
* Grant admin consent for delegated scopes or application permissions.
