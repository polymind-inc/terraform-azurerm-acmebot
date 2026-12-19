locals {
  acmebot_version   = "5.1.6"
  function_app_name = "func-acmebot-${random_string.random.result}"

  tags = {
    workload    = "acmebot"
    environment = "production"
  }
}

resource "random_string" "random" {
  length  = 4
  lower   = true
  upper   = false
  special = false
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "default" {
  name     = "rg-acmebot-enterprise-${random_string.random.result}"
  location = var.location
  tags     = local.tags
}

# Keep runtime and deployment storage roles off the certificate identity.
resource "azurerm_user_assigned_identity" "storage" {
  name                = "id-acmebot-storage-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

resource "azurerm_user_assigned_identity" "acmebot" {
  name                = "id-acmebot-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

data "azurerm_resource_group" "dns" {
  name = var.dns_resource_group_name
}

module "entra" {
  source = "../modules/entra"

  operator_object_id  = var.operator_object_id
  suffix              = random_string.random.result
  function_app_name   = local.function_app_name
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

# Key Vault holding issued certificates. Public network access is disabled and the
# vault is reached privately through the endpoint below.
resource "azurerm_key_vault" "default" {
  name                          = "kv-acmebot-${random_string.random.result}"
  resource_group_name           = azurerm_resource_group.default.name
  location                      = azurerm_resource_group.default.location
  sku_name                      = "standard"
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  rbac_authorization_enabled    = true
  public_network_access_enabled = false
  tags                          = local.tags

  network_acls {
    default_action = "Deny"
    bypass         = "None"
  }
}

# Acmebot uses the user-assigned identity to issue and store certificates.
resource "azurerm_role_assignment" "keyvault_certificates_officer" {
  scope                            = azurerm_key_vault.default.id
  role_definition_name             = "Key Vault Certificates Officer"
  principal_id                     = azurerm_user_assigned_identity.acmebot.principal_id
  skip_service_principal_aad_check = true
}

# Limit DNS-01 record management to the resource group containing the zones.
resource "azurerm_role_assignment" "dns_zone_contributor" {
  scope                            = data.azurerm_resource_group.dns.id
  role_definition_name             = "DNS Zone Contributor"
  principal_id                     = azurerm_user_assigned_identity.acmebot.principal_id
  skip_service_principal_aad_check = true
}

resource "azurerm_private_endpoint" "keyvault" {
  name                = "pep-kv-acmebot-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  subnet_id           = var.network.private_endpoints_subnet_id
  tags                = local.tags

  private_service_connection {
    name                           = "psc-kv-acmebot"
    private_connection_resource_id = azurerm_key_vault.default.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [var.private_dns_zone_ids["vault"]]
  }
}

module "acmebot" {
  source = "../../"

  name                          = local.function_app_name
  parent_id                     = azurerm_resource_group.default.id
  location                      = azurerm_resource_group.default.location
  maximum_instance_count        = 100
  instance_memory_in_mb         = 2048
  public_network_access_enabled = false
  tags                          = local.tags

  # Deploy the package after apply as described in the example README.
  skip_package_deployment = true

  acmebot = {
    app_role_required      = true
    use_system_name_server = true
    version                = local.acmebot_version
    mail_address           = var.mail_address
    vault_uri              = azurerm_key_vault.default.vault_uri

    # Acmebot authenticates to Key Vault and Azure DNS with the user-assigned identity.
    managed_identity_client_id = azurerm_user_assigned_identity.acmebot.client_id

    dns_providers = {
      azure_dns = {
        subscription_id = data.azurerm_client_config.current.subscription_id
      }
    }
  }

  managed_identities = {
    system_assigned = false
    user_assigned_resource_ids = [
      azurerm_user_assigned_identity.acmebot.id,
      azurerm_user_assigned_identity.storage.id,
      azurerm_user_assigned_identity.monitor.id,
      module.entra.identity_resource_id,
    ]
  }

  storage_managed_identity = {
    user_assigned_resource_id = azurerm_user_assigned_identity.storage.id
  }

  # VNET integration for outbound traffic. The Function App reaches its Storage
  # Account exclusively through the private endpoints below.
  virtual_network_subnet_id = var.network.functions_subnet_id

  storage_account = {
    account_replication_type      = "ZRS"
    public_network_access_enabled = false

    shared_access_key_enabled = false
    network_rules = {
      default_action      = "Deny"
      bypass              = ["None"]
      private_link_access = []
    }

    private_endpoints = {
      for service in ["blob", "queue", "table"] : service => {
        name                          = "pep-st-${service}-acmebot-${random_string.random.result}"
        subnet_resource_id            = var.network.private_endpoints_subnet_id
        subresource_name              = service
        private_dns_zone_resource_ids = [var.private_dns_zone_ids[service]]
      }
    }
  }

  private_endpoints = {
    sites = {
      subnet_resource_id            = var.network.private_endpoints_subnet_id
      private_dns_zone_resource_ids = [var.private_dns_zone_ids["sites"]]
    }
  }

  additional_app_settings = {
    APPLICATIONINSIGHTS_AUTHENTICATION_STRING = "Authorization=AAD;ClientId=${azurerm_user_assigned_identity.monitor.client_id}"
  }

  application_insights = {
    create      = false
    resource_id = azurerm_application_insights.default.id
  }

  lock = {
    kind = "CanNotDelete"
    name = "lock-${local.function_app_name}"
  }

  auth_settings = module.entra.auth_settings

  depends_on = [
    azurerm_monitor_private_link_scoped_service.default,
    azurerm_role_assignment.monitor,
    azurerm_role_assignment.keyvault_certificates_officer,
    azurerm_role_assignment.dns_zone_contributor,
    azurerm_private_endpoint.keyvault,
  ]
}
