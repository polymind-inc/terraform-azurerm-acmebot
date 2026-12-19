mock_provider "azapi" {}
mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = { id = "/subscriptions/22222222-2222-2222-2222-222222222222/resourceGroups/rg-public-dns-acmebot" }
  }
  mock_data "azurerm_client_config" {
    defaults = { tenant_id = "11111111-1111-1111-1111-111111111111", subscription_id = "22222222-2222-2222-2222-222222222222" }
  }
}

mock_provider "azuread" {
  mock_data "azuread_client_config" {
    defaults = { object_id = "33333333-3333-3333-3333-333333333333", tenant_id = "11111111-1111-1111-1111-111111111111" }
  }
}

mock_provider "random" {}


run "private_deployment" {
  command = plan

  assert {
    condition = (
      !azurerm_key_vault.default.public_network_access_enabled &&
      azurerm_private_endpoint.keyvault.subnet_id == var.network.private_endpoints_subnet_id &&
      toset(keys(module.acmebot.private_endpoints)) == toset(["sites"]) &&
      toset(keys(module.acmebot.storage_account_private_endpoints)) == toset(["blob", "queue", "table"])
    )
    error_message = "Expected private endpoints for the app, storage and Key Vault."
  }

  assert {
    condition = (
      !azurerm_application_insights.default.local_authentication_enabled &&
      !azurerm_log_analytics_workspace.default.local_authentication_enabled &&
      length(azurerm_monitor_private_link_scoped_service.default) == 2
    )
    error_message = "Both monitoring resources must require Entra authentication and join the existing scope."
  }
}
