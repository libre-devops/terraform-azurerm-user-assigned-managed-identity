provider "azurerm" {
  features {}

  # azurerm 5 registers no resource providers by default, so name the ones this example needs.
  resource_providers_to_register = [
    "Microsoft.ManagedIdentity",
  ]

  storage_use_azuread = true
  use_oidc            = true
}

# azapi writes the assignment restriction of each identity that sets assignment_restrictions.
provider "azapi" {
  use_oidc = true
}
