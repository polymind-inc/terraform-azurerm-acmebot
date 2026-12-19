# Only the Functions host needs to publish telemetry. Scope its role to this component.
resource "azurerm_user_assigned_identity" "monitor" {
  name                = "id-acmebot-monitor-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "monitor" {
  scope                            = azurerm_application_insights.default.id
  role_definition_name             = "Monitoring Metrics Publisher"
  principal_id                     = azurerm_user_assigned_identity.monitor.principal_id
  skip_service_principal_aad_check = true
}

resource "azurerm_log_analytics_workspace" "default" {
  name                           = "law-acmebot-${random_string.random.result}"
  location                       = azurerm_resource_group.default.location
  resource_group_name            = azurerm_resource_group.default.name
  sku                            = "PerGB2018"
  local_authentication_enabled   = false
  retention_in_days              = 90
  internet_ingestion_access_type = "Disabled"
  internet_query_access_type     = "Disabled"
  tags                           = local.tags
}

resource "azurerm_application_insights" "default" {
  name                         = "appi-acmebot-${random_string.random.result}"
  location                     = azurerm_resource_group.default.location
  resource_group_name          = azurerm_resource_group.default.name
  workspace_id                 = azurerm_log_analytics_workspace.default.id
  local_authentication_enabled = false
  application_type             = "web"
  internet_ingestion_enabled   = false
  internet_query_enabled       = false
  tags                         = local.tags
}

resource "azurerm_monitor_private_link_scoped_service" "default" {
  for_each = {
    workspace = azurerm_log_analytics_workspace.default.id
    insights  = azurerm_application_insights.default.id
  }

  name                = "acmebot-${each.key}-${random_string.random.result}"
  resource_group_name = var.monitor_scope.resource_group_name
  scope_name          = var.monitor_scope.name
  linked_resource_id  = each.value
}
