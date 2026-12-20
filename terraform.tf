terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # Only for the assignment restrictions write: azurerm has no argument for them (see main.tf).
    # No azapi call is made for an identity that leaves assignment_restrictions unset. 2.11.0 is
    # the first azapi whose embedded schema has Microsoft.ManagedIdentity 2025-05-31-preview, and
    # azapi_update_resource sends only the properties that schema knows.
    azapi = {
      source  = "Azure/azapi"
      version = ">= 2.11.0, < 3.0.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}
