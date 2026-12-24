<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure User Assigned Managed Identity

User-assigned managed identities with federated credentials, so workloads authenticate without a
single client secret.

[![CI](https://github.com/libre-devops/terraform-azurerm-user-assigned-managed-identity/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azurerm-user-assigned-managed-identity/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azurerm-user-assigned-managed-identity?sort=semver&label=release)](https://github.com/libre-devops/terraform-azurerm-user-assigned-managed-identity/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azurerm-user-assigned-managed-identity)](./LICENSE)

---

## Overview

Identities keyed by name, each optionally carrying **federated credentials** (keyed by credential
name) for workload identity federation: an external OIDC issuer (GitHub Actions, Kubernetes service
accounts, and so on) exchanges its own token for the identity, so no client secret ever exists. The
audience defaults to the standard `api://AzureADTokenExchange`, and a plan-time check catches the
duplicate (issuer, subject) pairs Azure would reject at the API.

Two inputs limit where an identity can be assigned (see
[Isolation scope and assignment restrictions](#isolation-scope-and-assignment-restrictions)):

- **`isolation_scope`**: `None` or `Regional`. A Regional identity can be assigned only to resources
  in its own region and to global resources.
- **`assignment_restrictions`** (preview, opt-in): the resource providers (`Microsoft.Compute`) or
  resource types (`Microsoft.Web/sites`) the identity can be assigned to. azurerm 5.16.0 has no
  argument for it, so the module sets it with an azapi write after the identity is created, only
  for the identities that ask.

Outputs cover everything composition needs: `principal_ids` (what RBAC assignments target, pairs with
the `role-assignment` module), `client_ids` (what workloads authenticate as), `tenant_ids`, plus ids,
zipmap, and the full resource objects. The resource group is passed by id and parsed.

[terraform-azapi-user-assigned-managed-identity](https://github.com/libre-devops/terraform-azapi-user-assigned-managed-identity)
is the azapi sister, with the same inputs. It sends the assignment restriction in the identity's own
create, so an identity never exists without its restriction and there is one resource per identity,
where this module has two.

## Usage

```hcl
module "user_assigned_managed_identity" {
  source  = "libre-devops/user-assigned-managed-identity/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids["rg-ldo-uks-prd-001"]
  location          = "uksouth"
  tags              = module.tags.tags

  user_assigned_identities = {
    "id-ldo-app-uks-prd-001" = {
      isolation_scope = "Regional"
      assignment_restrictions = {
        providers = ["Microsoft.Web/sites"]
      }
    }

    "id-ldo-ci-uks-prd-001" = {
      federated_credentials = {
        github-main = {
          issuer  = "https://token.actions.githubusercontent.com"
          subject = "repo:libre-devops/my-repo:ref:refs/heads/main"
        }
      }
    }
  }
}
```

The module requires the azapi provider as well as azurerm. A stack that sets no
`assignment_restrictions` makes no azapi call and needs no `provider "azapi"` block of its own.

## Isolation scope and assignment restrictions

Both limit where an identity can be **assigned**: the resource that runs as the identity. Neither
limits what the identity can reach; that stays with role assignments.

| Input | Values | Unset | Effect |
|-------|--------|-------|--------|
| `isolation_scope` | `None`, `Regional` | sent as `None` | `Regional`: the identity can be assigned only to resources in its own region, and to global resources. |
| `assignment_restrictions.providers` | resource provider namespaces and full resource types | nothing is sent | The identity can be assigned only to resources of the listed providers and types. |

- **Isolation scope is azurerm's own argument.** `azurerm_user_assigned_identity` accepts only
  `Regional`; left unset it sends `None`. The module takes both values and leaves the argument
  unset for `None`. It changes in place, in both directions.
- **Assignment restrictions are an azapi write.** `properties.assignmentRestrictions` is in
  `Microsoft.ManagedIdentity/userAssignedIdentities` from api-version 2025-05-31-preview. azurerm
  calls 2024-11-30. For each identity that sets `assignment_restrictions`, the module adds one
  `azapi_update_resource` at `user_assigned_identity_api_version`: it reads the identity, merges the
  restriction in and PUTs the result, so the tags and isolation scope azurerm owns go back as Azure
  holds them. An identity that leaves `assignment_restrictions` unset gets no azapi call.
- **Drift shows.** azapi reads the identity on every plan, so a restriction changed outside
  Terraform shows as a change, and the `assignment_restrictions` output is what Azure holds.
  azurerm's own updates of the identity (tags, isolation scope) keep the restriction.
- **Do not PATCH it by hand.** Azure removes every tag from an identity when a PATCH body carries
  no tags. `az identity update --resource-restriction` keeps them.
- **Entry format.** `Microsoft.Storage` allows every type of that provider.
  `Microsoft.Storage/storageAccounts` allows that type only. `Microsoft.Storage/*` is how the portal
  shows a whole provider; the API does not accept it, and a validation here refuses it. Azure
  compares entries without case, so the module refuses the same entry in two casings. Azure stores
  and returns the list as it was sent, order and casing included.
- **A refused assignment** fails on the resource that is given the identity, not on the identity:
  `FailedIdentityOperation`, "Azure resource '<resource id>' does not have access to identity
  '<identity id>' with assignment restrictions". Add the resource's type to the list, then assign.
- **The list must cover what the identity is already assigned to.** Azure refuses a list that leaves
  out a type the identity is assigned to, whether an entry is being taken out or a restriction is
  being added to an identity in use: 400 `BadRequest`, "Failed to save properties: Existing
  assignments: ['microsoft.logic/workflows']". Unassign the identity from those resources first, or
  keep their type in the list.
- **Unset is not empty.** Taking `assignment_restrictions` away from an identity removes the azapi
  resource from state and sends nothing, so the restriction is not removed. `{ providers = [] }`
  sends an empty list, which removes every restriction.
- **Order.** The outputs that hand an identity on (`ids`, `ids_zipmap`, `principal_ids`,
  `client_ids`, `user_assigned_identities`) and the federated credentials wait for the azapi write,
  so nothing assigns an identity before its restriction is in force.
- **Preview.** Assignment restrictions are in preview. A validation refuses
  `assignment_restrictions` with a `user_assigned_identity_api_version` older than
  2025-05-31-preview.

See what an identity holds, and where it is assigned (a new assignment takes about a minute to
appear in the second command):

```bash
az identity show --name <identity> --resource-group <rg> \
  --query "{isolationScope:isolationScope, providers:assignmentRestrictions.providers}"

az identity list-resources --name <identity> --resource-group <rg>
```

Microsoft's descriptions:
[assignment restriction](https://learn.microsoft.com/entra/identity/managed-identities-azure-resources/managed-identities-assignment-restriction),
[isolation scope](https://learn.microsoft.com/entra/identity/managed-identities-azure-resources/managed-identities-isolation-scope).

## Upgrading from 5.0.x to 5.1.0

No input or output is renamed and nothing is replaced. A stack that changes nothing plans no
changes.

- **The azapi provider is required** (`Azure/azapi`, `>= 2.11.0, < 3.0.0`). Run
  `terraform init -upgrade` once. No azapi call is made until an identity sets
  `assignment_restrictions`; a stack that does set it should configure `provider "azapi"` the way it
  configures azurerm (the complete example does).
- **`isolation_scope` accepts `None`** as well as `Regional`. `None` and unset plan the same.
- **New inputs:** `assignment_restrictions` and `timeouts` per identity, `timeouts` per federated
  credential, and `user_assigned_identity_api_version`. All are optional and unset by default.
- **New output:** `assignment_restrictions`.

## Examples

- [`examples/minimal`](./examples/minimal) - one identity, required inputs only.
- [`examples/complete`](./examples/complete) - the full surface: a CI identity with two GitHub Actions
  federated credentials, an app identity with isolation scope `Regional` and an assignment
  restriction to virtual machines and App Service apps, an identity with an explicit empty
  restriction, and a plain identity.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `token_exchange_audience` | `azurerm_federated_identity_credential` | Set audience to `api://AzureADTokenExchange` alone, with USGov or China at the end in those clouds, so that a token issued for something else cannot be exchanged for this identity. Ignore this if the issuer cannot send it. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy recipes mirror the action,
including the storage firewall dance; `just e2e` applies an example then always destroys it,
defaulting to `minimal`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in a table
here so the reason is auditable.

There are currently **no exceptions**: the module and its examples scan clean. Federated credentials
exist to REMOVE standing secrets, so there is nothing to waive.

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here recording the reason. Both the file and
the table are reviewed in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
