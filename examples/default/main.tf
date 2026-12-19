provider "azurerm" {
  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
  }
}

terraform {
  required_version = ">= 1.12.0, < 2.0.0"

  required_providers {
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

locals {
  acmebot_version   = "5.0.1"
  function_app_name = "func-acmebot-${random_string.random.result}"
  tags              = { workload = "acmebot" }
}

module "entra" {
  source = "../modules/entra"

  suffix              = random_string.random.result
  function_app_name   = local.function_app_name
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location
  tags                = local.tags
}

resource "random_string" "random" {
  length  = 4
  lower   = true
  upper   = false
  special = false
}

data "azurerm_client_config" "current" {
}

resource "azurerm_resource_group" "default" {
  name     = "rg-acmebot"
  location = "westus2"
}

resource "azurerm_key_vault" "default" {
  name                = "kv-acmebot-${random_string.random.result}"
  resource_group_name = azurerm_resource_group.default.name
  location            = azurerm_resource_group.default.location

  sku_name = "standard"

  rbac_authorization_enabled = true
  tenant_id                  = data.azurerm_client_config.current.tenant_id
}

resource "azurerm_role_assignment" "default" {
  scope                = azurerm_key_vault.default.id
  role_definition_name = "Key Vault Certificates Officer"
  principal_id         = module.acmebot.system_assigned_mi_principal_id
}

# Quickstart only. The complete example limits this role to the DNS resource group.
resource "azurerm_role_assignment" "dns" {
  scope                = "/subscriptions/${data.azurerm_client_config.current.subscription_id}"
  role_definition_name = "DNS Zone Contributor"
  principal_id         = module.acmebot.system_assigned_mi_principal_id
}

module "acmebot" {
  source = "../../"

  name                          = local.function_app_name
  parent_id                     = azurerm_resource_group.default.id
  location                      = azurerm_resource_group.default.location
  maximum_instance_count        = 50
  instance_memory_in_mb         = 2048
  public_network_access_enabled = true
  tags                          = local.tags

  # Deploy the package after apply as described in the example README.
  skip_package_deployment = true

  acmebot = {
    app_role_required = true
    version           = local.acmebot_version
    mail_address      = "admin@example.com"
    vault_uri         = azurerm_key_vault.default.vault_uri

    dns_providers = {
      azure_dns = {
        subscription_id = data.azurerm_client_config.current.subscription_id
      }
    }
  }

  managed_identities = {
    system_assigned            = true
    user_assigned_resource_ids = [module.entra.identity_resource_id]
  }

  auth_settings = module.entra.auth_settings

  storage_account = {
    public_network_access_enabled = true
  }

  site_config = {
    ip_restriction_default_action     = "Allow"
    scm_ip_restriction_default_action = "Allow"
    scm_use_main_ip_restriction       = false
  }
}

output "system_assigned_mi_principal_id" {
  value     = module.acmebot.system_assigned_mi_principal_id
  sensitive = true
}

output "function_app_resource_id" {
  value = module.acmebot.resource_id
}

output "acmebot_version" {
  value = local.acmebot_version
}

output "entra_application_client_id" {
  description = "Application (client) ID to verify before granting admin consent."
  value       = module.entra.auth_settings.microsoft_entra.client_id
}

output "dashboard_url" {
  value = "https://${local.function_app_name}.azurewebsites.net/"
}
