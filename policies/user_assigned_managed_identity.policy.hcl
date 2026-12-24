# The secure default of this module's federated credentials. In an HCP Terraform or Terraform Enterprise
# policy set it checks every azurerm_federated_identity_credential in a plan, whichever module or
# resource block it comes from.
policy {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}

resource_policy "azurerm_federated_identity_credential" "token_exchange_audience" {
  enforcement_level = "advisory"

  enforce {
    # Azure US Government and Azure in China have an audience of their own.
    condition = core::anytrue([
      for cloud in ["", "USGov", "China"] : core::toset(attrs.audience) == core::toset(["api://AzureADTokenExchange${cloud}"])
    ])
    error_message = "Set audience to api://AzureADTokenExchange alone, with USGov or China at the end in those clouds, so that a token issued for something else cannot be exchanged for this identity. Ignore this if the issuer cannot send it."
  }
}
