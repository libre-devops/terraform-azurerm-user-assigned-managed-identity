policytest {
  targets = ["user_assigned_managed_identity.policy.hcl"]
}

# What the module builds when only the required inputs are given.
resource "azurerm_federated_identity_credential" "module_defaults" {
  attrs = {
    audience = ["api://AzureADTokenExchange"]
  }
}

resource "azurerm_federated_identity_credential" "us_government" {
  attrs = {
    audience = ["api://AzureADTokenExchangeUSGov"]
  }
}

resource "azurerm_federated_identity_credential" "china" {
  attrs = {
    audience = ["api://AzureADTokenExchangeChina"]
  }
}

resource "azurerm_federated_identity_credential" "another_audience" {
  expect_failure = true
  attrs = {
    audience = ["https://example.com"]
  }
}

resource "azurerm_federated_identity_credential" "no_audience" {
  expect_failure = true
  attrs = {
    audience = []
  }
}
