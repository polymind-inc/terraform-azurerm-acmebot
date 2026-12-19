locals {
  acmebot_version   = "5.0.1"
  function_app_name = "func-acmebot-${random_string.random.result}"

  tags = {
    workload    = "acmebot"
    environment = "production"
  }

  # Private DNS zones keyed by the private endpoint they back. The first four are
  # passed to the module; "vault" backs the example-managed Key Vault endpoint.
  private_dns_zones = {
    sites = "privatelink.azurewebsites.net"
    blob  = "privatelink.blob.core.windows.net"
    queue = "privatelink.queue.core.windows.net"
    table = "privatelink.table.core.windows.net"
    vault = "privatelink.vaultcore.azure.net"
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
  name     = "rg-acmebot-complete"
  location = "eastus2"
  tags     = local.tags
}

# User-assigned identity shared by the Function App for both the Acmebot workload
# (Key Vault access) and AzureWebJobsStorage, so RBAC can be granted up front.
resource "azurerm_user_assigned_identity" "acmebot" {
  name                = "id-acmebot-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

variable "operator_object_id" {
  type        = string
  description = "Object ID of the Entra user granted both certificate roles. Defaults to the signed-in user. Set explicitly for automated deployments."
  default     = null

  validation {
    condition     = var.operator_object_id == null || can(regex("(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.operator_object_id))
    error_message = "operator_object_id must be an Entra user object ID in UUID format."
  }
}

variable "dns_resource_group_name" {
  type        = string
  description = "Existing resource group containing the public Azure DNS zones in this subscription."
  nullable    = false

  validation {
    condition     = length(trimspace(var.dns_resource_group_name)) > 0
    error_message = "dns_resource_group_name must name an existing DNS resource group."
  }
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
    bypass         = "AzureServices"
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
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = "psc-kv-acmebot"
    private_connection_resource_id = azurerm_key_vault.default.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.default["vault"].id]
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
    app_role_required = true
    version           = local.acmebot_version
    mail_address      = "admin@example.com"
    vault_uri         = azurerm_key_vault.default.vault_uri

    # Acmebot authenticates to Key Vault and Azure DNS with the user-assigned identity.
    managed_identity_client_id = azurerm_user_assigned_identity.acmebot.client_id

    dns_providers = {
      azure_dns = {
        subscription_id = data.azurerm_client_config.current.subscription_id
      }
    }
  }

  # Disable the system-assigned identity and route both the Acmebot workload and
  # AzureWebJobsStorage through the attached user-assigned identity.
  managed_identities = {
    system_assigned            = false
    user_assigned_resource_ids = [azurerm_user_assigned_identity.acmebot.id, module.entra.identity_resource_id]
  }

  storage_managed_identity = {
    user_assigned_resource_id = azurerm_user_assigned_identity.acmebot.id
  }

  # VNET integration for outbound traffic. The Function App reaches its Storage
  # Account exclusively through the private endpoints below.
  virtual_network_subnet_id = azurerm_subnet.functions.id

  storage_account = {
    account_replication_type      = "ZRS"
    public_network_access_enabled = false

    private_endpoints = {
      blob = {
        name                          = "pep-st-blob-acmebot-${random_string.random.result}"
        subnet_resource_id            = azurerm_subnet.private_endpoints.id
        subresource_name              = "blob"
        private_dns_zone_resource_ids = [azurerm_private_dns_zone.default["blob"].id]
      }
      queue = {
        name                          = "pep-st-queue-acmebot-${random_string.random.result}"
        subnet_resource_id            = azurerm_subnet.private_endpoints.id
        subresource_name              = "queue"
        private_dns_zone_resource_ids = [azurerm_private_dns_zone.default["queue"].id]
      }
      table = {
        name                          = "pep-st-table-acmebot-${random_string.random.result}"
        subnet_resource_id            = azurerm_subnet.private_endpoints.id
        subresource_name              = "table"
        private_dns_zone_resource_ids = [azurerm_private_dns_zone.default["table"].id]
      }
    }
  }

  # Private ingress for the Function App. With public access disabled, this is the
  # only inbound path.
  private_endpoints = {
    sites = {
      subnet_resource_id            = azurerm_subnet.private_endpoints.id
      private_dns_zone_resource_ids = [azurerm_private_dns_zone.default["sites"].id]
    }
  }

  site_config = {
    vnet_route_all_enabled = true
  }

  log_analytics_workspace = {
    retention_in_days = 90
  }

  lock = {
    kind = "CanNotDelete"
    name = "lock-${local.function_app_name}"
  }

  auth_settings = module.entra.auth_settings

  # Ensure private DNS resolution is in place before the Function App is deployed
  # so it can reach Storage and Key Vault through their private endpoints.
  depends_on = [
    azurerm_private_dns_zone_virtual_network_link.default,
    azurerm_role_assignment.keyvault_certificates_officer,
    azurerm_role_assignment.dns_zone_contributor,
    azurerm_private_endpoint.keyvault,
  ]
}
