# Plan-time tests for the module. The azurerm and azapi providers are mocked, so no credentials, no
# features block, and no cloud calls are needed:
#   terraform init -backend=false && terraform test

mock_provider "azurerm" {
  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-mock"
    }
  }
}

mock_provider "azapi" {}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001"
  location          = "uksouth"
  tags              = { Environment = "tst" }
}

# Identities with merged tags and a federated credential carrying the standard audience default.
# Nothing here sets assignment_restrictions, so there is no azapi write.
run "identities_and_credentials" {
  command = apply

  variables {
    user_assigned_identities = {
      "id-app" = {
        tags = { Component = "app" }
        federated_credentials = {
          github-main = {
            issuer  = "https://token.actions.githubusercontent.com"
            subject = "repo:libre-devops/example:ref:refs/heads/main"
          }
        }
      }
      "id-plain" = {}
    }
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.this) == 2
    error_message = "Both identities should be created."
  }

  assert {
    condition     = azurerm_user_assigned_identity.this["id-app"].tags["Environment"] == "tst" && azurerm_user_assigned_identity.this["id-app"].tags["Component"] == "app"
    error_message = "Module tags and per-identity tags should merge."
  }

  assert {
    condition     = azurerm_federated_identity_credential.this["id-app|github-main"].audience[0] == "api://AzureADTokenExchange"
    error_message = "The federated credential audience should default to api://AzureADTokenExchange."
  }

  assert {
    condition     = azurerm_federated_identity_credential.this["id-app|github-main"].name == "github-main"
    error_message = "The credential name should be the map key."
  }

  assert {
    condition     = length(azapi_update_resource.assignment_restrictions) == 0
    error_message = "No identity sets assignment_restrictions, so there should be no azapi write."
  }

  assert {
    condition     = output.assignment_restrictions["id-app"] == null && output.assignment_restrictions["id-plain"] == null
    error_message = "assignment_restrictions should be null for an identity that leaves it unset."
  }
}

# isolation_scope Regional passes through. None is sent by leaving azurerm's argument unset.
run "isolation_scope_passthrough" {
  command = apply

  variables {
    user_assigned_identities = {
      "id-isolated" = { isolation_scope = "Regional" }
      "id-global"   = { isolation_scope = "None" }
      "id-unset"    = {}
    }
  }

  assert {
    condition     = azurerm_user_assigned_identity.this["id-isolated"].isolation_scope == "Regional"
    error_message = "isolation_scope Regional should pass through."
  }

  assert {
    condition     = azurerm_user_assigned_identity.this["id-global"].isolation_scope == null
    error_message = "isolation_scope None should leave azurerm's argument unset, which azurerm sends as None."
  }

  assert {
    condition     = azurerm_user_assigned_identity.this["id-unset"].isolation_scope == null
    error_message = "isolation_scope unset should leave azurerm's argument unset."
  }
}

# An invalid isolation_scope is rejected by variable validation.
run "rejects_invalid_isolation_scope" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-bad" = { isolation_scope = "Zonal" }
    }
  }

  expect_failures = [var.user_assigned_identities]
}

# assignment_restrictions is opt-in: only the identity that sets it gets the azapi write.
run "assignment_restrictions_write_is_opt_in" {
  command = apply

  variables {
    user_assigned_identities = {
      "id-restricted" = {
        isolation_scope = "Regional"
        assignment_restrictions = {
          providers = ["Microsoft.Compute", "Microsoft.Web/sites"]
        }
      }
      "id-plain" = {}
    }
  }

  assert {
    condition     = keys(azapi_update_resource.assignment_restrictions) == ["id-restricted"]
    error_message = "Only the identity that sets assignment_restrictions should get the azapi write."
  }

  assert {
    condition     = azapi_update_resource.assignment_restrictions["id-restricted"].resource_id == azurerm_user_assigned_identity.this["id-restricted"].id
    error_message = "The write should target the identity azurerm created."
  }

  assert {
    condition     = azapi_update_resource.assignment_restrictions["id-restricted"].type == "Microsoft.ManagedIdentity/userAssignedIdentities@2025-05-31-preview"
    error_message = "The write should use the default api-version, 2025-05-31-preview."
  }

  assert {
    condition     = join(",", azapi_update_resource.assignment_restrictions["id-restricted"].body.properties.assignmentRestrictions.providers) == "Microsoft.Compute,Microsoft.Web/sites"
    error_message = "assignment_restrictions.providers should be sent as assignmentRestrictions.providers."
  }

  assert {
    condition     = keys(azapi_update_resource.assignment_restrictions["id-restricted"].body.properties) == ["assignmentRestrictions"]
    error_message = "The body should carry assignmentRestrictions only: azapi merges it into the identity it reads, so tags and isolationScope stay azurerm's."
  }
}

# An empty list is sent, not left out: it is how a restriction is removed.
run "empty_assignment_restrictions_are_sent" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-empty-list" = { assignment_restrictions = { providers = [] } }
      "id-empty"      = { assignment_restrictions = {} }
    }
  }

  assert {
    condition     = length(azapi_update_resource.assignment_restrictions["id-empty-list"].body.properties.assignmentRestrictions.providers) == 0
    error_message = "{ providers = [] } should send an empty providers list."
  }

  assert {
    condition     = length(azapi_update_resource.assignment_restrictions["id-empty"].body.properties.assignmentRestrictions.providers) == 0
    error_message = "assignment_restrictions = {} should send an empty providers list."
  }
}

# The restriction Azure returns is what the output carries.
run "assignment_restrictions_output" {
  command = apply

  # A name no earlier run has applied, so the resource is created here and takes the override.

  variables {
    user_assigned_identities = {
      "id-reported" = { assignment_restrictions = { providers = ["Microsoft.Web/sites"] } }
    }
  }

  override_resource {
    target = azapi_update_resource.assignment_restrictions["id-reported"]
    values = {
      output = {
        properties = {
          assignmentRestrictions = { providers = ["Microsoft.Web/sites"] }
        }
      }
    }
  }

  assert {
    condition     = output.assignment_restrictions["id-reported"] == tolist(["Microsoft.Web/sites"])
    error_message = "assignment_restrictions should carry the providers Azure returned."
  }
}

# The wildcard form the portal shows is not a value the API takes.
run "rejects_wildcard_provider" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-bad" = { assignment_restrictions = { providers = ["Microsoft.Storage/*"] } }
    }
  }

  expect_failures = [var.user_assigned_identities]
}

# Azure compares the entries without case, so the same entry in two casings is a duplicate.
run "rejects_duplicate_provider" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-bad" = { assignment_restrictions = { providers = ["Microsoft.Web/sites", "microsoft.web/Sites"] } }
    }
  }

  expect_failures = [var.user_assigned_identities]
}

# assignmentRestrictions does not exist before 2025-05-31-preview.
run "rejects_assignment_restrictions_on_an_older_api_version" {
  command = plan

  variables {
    user_assigned_identity_api_version = "2024-11-30"
    user_assigned_identities = {
      "id-restricted" = { assignment_restrictions = { providers = ["Microsoft.Compute"] } }
    }
  }

  expect_failures = [var.user_assigned_identity_api_version]
}

# timeouts pass through per identity and per credential, and the azapi write takes the identity's.
run "timeouts_passthrough" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-slow" = {
        timeouts                = { create = "45m", update = "20m" }
        assignment_restrictions = { providers = ["Microsoft.Compute"] }
        federated_credentials = {
          github-main = {
            issuer   = "https://token.actions.githubusercontent.com"
            subject  = "repo:libre-devops/example:ref:refs/heads/main"
            timeouts = { delete = "10m" }
          }
        }
      }
    }
  }

  assert {
    condition     = azurerm_user_assigned_identity.this["id-slow"].timeouts.create == "45m" && azurerm_user_assigned_identity.this["id-slow"].timeouts.delete == null
    error_message = "The identity's timeouts should pass through, with unset keys left to the provider."
  }

  assert {
    condition     = azurerm_federated_identity_credential.this["id-slow|github-main"].timeouts.delete == "10m" && azurerm_federated_identity_credential.this["id-slow|github-main"].timeouts.create == null
    error_message = "The credential's timeouts should pass through, with unset keys left to the provider."
  }

  assert {
    condition     = azapi_update_resource.assignment_restrictions["id-slow"].timeouts.create == "20m" && azapi_update_resource.assignment_restrictions["id-slow"].timeouts.update == "20m"
    error_message = "The azapi write is a write on the identity, so it should take the identity's update timeout."
  }
}

# Duplicate (issuer, subject) pairs on one identity trip the uniqueness check.
run "flags_duplicate_issuer_subject" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-app" = {
        federated_credentials = {
          one = {
            issuer  = "https://token.actions.githubusercontent.com"
            subject = "repo:libre-devops/example:ref:refs/heads/main"
          }
          two = {
            issuer  = "https://token.actions.githubusercontent.com"
            subject = "repo:libre-devops/example:ref:refs/heads/main"
          }
        }
      }
    }
  }

  expect_failures = [check.issuer_subject_pairs_are_unique]
}

# A non-standard audience trips the advisory check.
run "flags_non_standard_audience" {
  command = plan

  variables {
    user_assigned_identities = {
      "id-app" = {
        federated_credentials = {
          odd = {
            issuer   = "https://token.actions.githubusercontent.com"
            subject  = "repo:libre-devops/example:ref:refs/heads/main"
            audience = ["api://custom"]
          }
        }
      }
    }
  }

  expect_failures = [check.audience_is_standard]
}
