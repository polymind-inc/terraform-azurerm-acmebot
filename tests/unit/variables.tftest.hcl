mock_provider "azapi" {
  mock_data "azapi_client_config" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
      tenant_id       = "00000000-0000-0000-0000-000000000000"
      object_id       = "00000000-0000-0000-0000-000000000000"
      client_id       = "00000000-0000-0000-0000-000000000000"
    }
  }

  mock_data "azapi_resource_action" {
    defaults = {
      output = {
        functionKeys = {
          default = "test-function-key"
        }
      }
    }
  }

  mock_data "azapi_resource" {
    defaults = {
      output = {
        properties = {
          clientId            = "11111111-1111-1111-1111-111111111111"
          principalId         = "22222222-2222-2222-2222-222222222222"
          ConnectionString    = "InstrumentationKey=33333333-3333-3333-3333-333333333333;IngestionEndpoint=https://eastus-0.in.applicationinsights.azure.com/"
          WorkspaceResourceId = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.OperationalInsights/workspaces/log-existing"
          primaryEndpoints = {
            blob  = "https://stacmebottest.blob.core.windows.net/"
            queue = "https://stacmebottest.queue.core.windows.net/"
            table = "https://stacmebottest.table.core.windows.net/"
          }
        }
      }
    }
  }
}
mock_provider "random" {}
mock_provider "modtm" {}

variables {
  name      = "func-acmebot-test"
  parent_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-acmebot-test"
  location  = "eastus"

  acmebot = {
    version      = "5.0.1"
    mail_address = "test@example.com"
    vault_uri    = "https://kv-acmebot-test.vault.azure.net/"

    dns_providers = {
      azure_dns = {
        subscription_id = "00000000-0000-0000-0000-000000000000"
      }
    }
  }

  managed_identities = {
    system_assigned = true
  }

  virtual_network_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-acmebot"

  storage_account = {
    private_endpoints = {
      blob = {
        subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
        subresource_name   = "blob"
        private_dns_zone_resource_ids = [
          "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
        ]
      }
      queue = {
        subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
        subresource_name   = "queue"
        private_dns_zone_resource_ids = [
          "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/privateDnsZones/privatelink.queue.core.windows.net"
        ]
      }
      table = {
        subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
        subresource_name   = "table"
        private_dns_zone_resource_ids = [
          "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/privateDnsZones/privatelink.table.core.windows.net"
        ]
      }
    }
  }

  private_endpoints = {
    primary = {
      subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-private-endpoints"
      private_dns_zone_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/privateDnsZones/privatelink.azurewebsites.net"
      ]
    }
  }
}

run "default_inputs_plan_successfully" {
  command = plan

  override_resource {
    target          = azapi_resource.application_insights[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-acmebot-test/providers/Microsoft.Insights/components/appi-Test"
      output = {
        properties = {
          ConnectionString = "InstrumentationKey=33333333-3333-3333-3333-333333333333"
        }
      }
    }
  }

  assert {
    condition     = module.this.resource.tags["hidden-link: /app-insights-resource-id"] == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-acmebot-test/providers/microsoft.insights/components/appi-Test"
    error_message = "The Function App should link to the created Application Insights component using Azure portal casing."
  }

  assert {
    condition     = length(azapi_resource.deployment) == 0
    error_message = "The module should skip OneDeploy by default."
  }

  assert {
    condition     = length(data.azapi_resource_action.function_host_keys) == 0 && output.api_key == null
    error_message = "The module should neither read nor export host keys by default."
  }
}

run "onedeploy_can_be_enabled" {
  command = plan

  variables {
    skip_package_deployment = false
    export_api_key          = true
  }

  assert {
    condition     = length(azapi_resource.deployment) == 1 && length(data.azapi_resource_action.function_host_keys) == 1
    error_message = "Explicit OneDeploy and host key export should plan both operations."
  }

  assert {
    condition = (
      azapi_resource.deployment[0].body.properties.type == "zip" &&
      azapi_resource.deployment[0].body.properties.packageUri == "https://github.com/polymind-inc/acmebot/releases/download/v5.0.1/acmebot.zip" &&
      azapi_resource.deployment[0].body.properties.remoteBuild == false
    )
    error_message = "OneDeploy should use the requested prebuilt Acmebot release without a remote build."
  }
}

run "default_package_deployment_cannot_export_api_key" {
  command = plan

  variables {
    export_api_key = true
  }

  expect_failures = [var.skip_package_deployment]
}

run "app_roles_can_be_required" {
  command = plan

  variables {
    acmebot = {
      version           = "5.0.1"
      mail_address      = "test@example.com"
      vault_uri         = "https://kv-acmebot-test.vault.azure.net/"
      app_role_required = true

      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  assert {
    condition     = local.acmebot_app_settings["Acmebot__RequireAppRoles"] == "true"
    error_message = "App role enforcement should use Acmebot's RequireAppRoles setting."
  }

  assert {
    condition     = !contains(keys(local.acmebot_app_settings), "Acmebot__AppRoleRequired")
    error_message = "The obsolete AppRoleRequired setting should not be emitted."
  }
}

run "package_deployment_can_be_skipped" {
  command = plan

  variables {
    skip_package_deployment = true
  }

  assert {
    condition     = length(azapi_resource.deployment) == 0
    error_message = "The OneDeploy resource should not be planned when package deployment is skipped."
  }
}

run "skipped_package_deployment_cannot_export_api_key" {
  command = plan

  variables {
    skip_package_deployment = true
    export_api_key          = true
  }

  expect_failures = [var.skip_package_deployment]
}

run "sovereign_environment_plan_successfully" {
  command = plan

  variables {
    acmebot = {
      version      = "5.0.1"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.us/"
      environment  = "AzureUSGovernment"

      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }
}

run "parent_id_must_be_resource_group_id" {
  command = plan

  variables {
    parent_id = "/subscriptions/00000000-0000-0000-0000-000000000000/not-a-resource-group"
  }

  expect_failures = [var.parent_id]
}

run "private_defaults_require_function_private_endpoint" {
  command = plan

  variables {
    private_endpoints = {}
  }

  expect_failures = [var.public_network_access_enabled]
}

run "name_must_be_within_length" {
  command = plan

  variables {
    name = "a"
  }

  expect_failures = [var.name]
}

run "acmebot_version_must_be_semver" {
  command = plan

  variables {
    acmebot = {
      version      = "not-semver"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_version_must_be_v5_or_later" {
  command = plan

  variables {
    acmebot = {
      version      = "4.9.9"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_mail_address_must_not_include_mailto_prefix" {
  command = plan

  variables {
    acmebot = {
      version      = "5.0.1"
      mail_address = "mailto:test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_environment_must_be_supported" {
  command = plan

  variables {
    acmebot = {
      version      = "5.0.1"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      environment  = "AzureMoonCloud"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_renew_before_expiry_must_be_in_range" {
  command = plan

  variables {
    acmebot = {
      version             = "5.0.1"
      mail_address        = "test@example.com"
      vault_uri           = "https://kv-acmebot-test.vault.azure.net/"
      renew_before_expiry = 366
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_managed_identity_client_id_must_be_guid" {
  command = plan

  variables {
    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "not-a-guid"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_requires_at_least_one_dns_provider" {
  command = plan

  variables {
    acmebot = {
      version       = "5.0.1"
      mail_address  = "test@example.com"
      vault_uri     = "https://kv-acmebot-test.vault.azure.net/"
      dns_providers = {}
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_external_account_binding_algorithm_must_be_supported" {
  command = plan

  variables {
    acmebot = {
      version      = "5.0.1"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      external_account_binding = {
        key_id    = "test-key-id"
        hmac_key  = "test-hmac-key"
        algorithm = "HS1024"
      }
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "storage_account_name_must_be_lowercase_alphanumeric" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      name                          = "BAD-NAME"
      public_network_access_enabled = true
    }
  }

  expect_failures = [var.storage_account]
}

run "storage_account_replication_type_must_be_allowed_value" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      public_network_access_enabled = true
      account_replication_type      = "INVALID"
    }
  }

  expect_failures = [var.storage_account]
}

run "instance_memory_in_mb_must_be_supported_value" {
  command = plan

  variables {
    instance_memory_in_mb = 1024
  }

  expect_failures = [var.instance_memory_in_mb]
}

run "maximum_instance_count_must_be_in_range" {
  command = plan

  variables {
    maximum_instance_count = 2000
  }

  expect_failures = [var.maximum_instance_count]
}

run "log_analytics_workspace_retention_must_be_in_range" {
  command = plan

  variables {
    log_analytics_workspace = {
      retention_in_days = 10
    }
  }

  expect_failures = [var.log_analytics_workspace]
}

run "log_analytics_workspace_resource_id_must_be_workspace" {
  command = plan

  variables {
    log_analytics_workspace = {
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.Insights/components/appi-acmebot"
    }
  }

  expect_failures = [var.log_analytics_workspace]
}

run "application_insights_resource_id_must_be_component" {
  command = plan

  variables {
    application_insights = {
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.OperationalInsights/workspaces/log-acmebot"
    }
  }

  expect_failures = [var.application_insights]
}

run "existing_monitoring_resources_plan_successfully" {
  command = plan

  variables {
    tags = {
      environment = "test"
    }

    log_analytics_workspace = {
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.OperationalInsights/workspaces/log-acmebot"
    }

    application_insights = {
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.Insights/components/appi-acmebot"
    }
  }

  assert {
    condition     = module.this.resource.tags["environment"] == "test" && module.this.resource.tags["hidden-link: /app-insights-resource-id"] == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/microsoft.insights/components/appi-acmebot"
    error_message = "The Function App should preserve user tags and link to the existing Application Insights component."
  }
}

run "existing_application_insights_without_workspace_plans_successfully" {
  command = plan

  variables {
    application_insights = {
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.Insights/components/appi-acmebot"
    }
  }
}

run "application_insights_create_false_selects_existing_component" {
  command = plan

  variables {
    application_insights = {
      create      = false
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.Insights/components/appi-acmebot"
    }
  }

  assert {
    condition     = length(azapi_resource.application_insights) == 0
    error_message = "The module should not create Application Insights when application_insights.create is false."
  }

  assert {
    condition     = length(data.azapi_resource.application_insights) == 1
    error_message = "The module should read the supplied Application Insights component when application_insights.create is false."
  }

  assert {
    condition     = length(azapi_resource.log_analytics_workspace) == 0
    error_message = "The module should obtain the workspace from the supplied Application Insights component."
  }
}

run "application_insights_create_false_requires_resource_id" {
  command = plan

  variables {
    application_insights = {
      create = false
    }
  }

  expect_failures = [var.application_insights]
}

run "application_insights_create_true_rejects_resource_id" {
  command = plan

  variables {
    application_insights = {
      create      = true
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-observability/providers/Microsoft.Insights/components/appi-acmebot"
    }
  }

  expect_failures = [var.application_insights]
}

run "lock_kind_must_be_allowed_value" {
  command = plan

  variables {
    lock = {
      kind = "Invalid"
    }
  }

  expect_failures = [var.lock]
}

run "additional_app_settings_cannot_use_reserved_prefixes" {
  command = plan

  variables {
    additional_app_settings = {
      "Acmebot__Contacts" = "override@example.com"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "additional_app_settings_cannot_override_azure_web_jobs_storage" {
  command = plan

  variables {
    additional_app_settings = {
      "AzureWebJobsStorage__clientId" = "00000000-0000-0000-0000-000000000000"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "auth_settings_requires_client_secret" {
  command = plan

  variables {
    auth_settings = {
      enabled = true
      microsoft_entra = {
        client_id            = "00000000-0000-0000-0000-000000000000"
        client_secret        = null
        tenant_auth_endpoint = "https://login.microsoftonline.com/00000000-0000-0000-0000-000000000000/v2.0"
      }
    }
  }

  expect_failures = [var.auth_settings]
}

run "disabled_auth_settings_do_not_require_client_secret" {
  command = plan

  variables {
    auth_settings = {
      enabled = false
    }
  }

  assert {
    condition     = length(local.auth_app_settings) == 0
    error_message = "The authentication secret app setting should be omitted when no client secret is supplied."
  }
}

run "system_assigned_disabled_requires_storage_identity" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = false
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }

    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "11111111-1111-1111-1111-111111111111"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.storage_managed_identity]
}

run "user_assigned_storage_identity_plan_successfully" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = false
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }

    storage_managed_identity = {
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
    }

    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "11111111-1111-1111-1111-111111111111"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }
}

run "storage_user_assigned_identity_must_be_attached" {
  command = plan

  variables {
    storage_managed_identity = {
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
    }
  }

  expect_failures = [var.storage_managed_identity]
}

run "acmebot_managed_identity_client_id_required_without_system_assigned_identity" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = false
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }

    storage_managed_identity = {
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
    }
  }

  expect_failures = [var.acmebot]
}

run "acmebot_managed_identity_client_id_requires_attached_identity" {
  command = plan

  variables {
    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "00000000-0000-0000-0000-000000000000"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  expect_failures = [var.acmebot]
}

run "custom_dns_propagation_seconds_is_string" {
  command = plan

  variables {
    acmebot = {
      version      = "5.0.1"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-acmebot-test.vault.azure.net/"
      dns_providers = {
        custom_dns = {
          endpoint = "https://dns.example.com/"
          api_key  = "test-api-key"
        }
      }
    }
  }

  assert {
    condition     = local.acmebot_app_settings["Acmebot__CustomDns__PropagationSeconds"] == "180"
    error_message = "Custom DNS propagation seconds should be emitted as a string app setting."
  }
}

run "virtual_network_subnet_id_must_be_subnet_resource_id" {
  command = plan

  variables {
    virtual_network_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/not-a-subnet"
  }

  expect_failures = [var.virtual_network_subnet_id]
}

run "function_app_private_endpoint_required_when_public_access_disabled" {
  command = plan

  variables {
    public_network_access_enabled = false
    private_endpoints             = {}
  }

  expect_failures = [var.public_network_access_enabled]
}

run "storage_public_access_disabled_requires_blob_queue_and_table_private_endpoints" {
  command = plan

  variables {
    storage_account = {
      public_network_access_enabled = false
      private_endpoints = {
        blob = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "blob"
        }
      }
    }
  }

  expect_failures = [var.storage_account]
}

run "storage_public_access_disabled_requires_virtual_network_integration" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      public_network_access_enabled = false
      private_endpoints = {
        blob = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "blob"
        }
        queue = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "queue"
        }
        table = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "table"
        }
      }
    }
  }

  expect_failures = [var.virtual_network_subnet_id]
}

run "storage_network_rules_default_action_must_be_allowed_value" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      public_network_access_enabled = true
      network_rules = {
        default_action = "Audit"
      }
    }
  }

  expect_failures = [var.storage_account]
}

run "storage_blob_delete_retention_days_must_be_in_range" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      public_network_access_enabled = true
      blob_properties = {
        delete_retention_policy = {
          enabled = true
          days    = 366
        }
      }
    }
  }

  expect_failures = [var.storage_account]
}

run "storage_private_endpoint_requires_virtual_network_integration" {
  command = plan

  variables {
    virtual_network_subnet_id = null

    storage_account = {
      private_endpoints = {
        blob = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "blob"
        }
        queue = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "queue"
        }
        table = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-storage-private-endpoints"
          subresource_name   = "table"
        }
      }
    }
  }

  expect_failures = [var.virtual_network_subnet_id]
}

run "virtual_network_integration_requires_storage_private_endpoint" {
  command = plan

  variables {
    virtual_network_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-acmebot"
    storage_account = {
      public_network_access_enabled = true
      private_endpoints             = {}
    }
  }

  expect_failures = [var.virtual_network_subnet_id]
}

run "storage_private_endpoint_subnet_must_differ_from_integration_subnet" {
  command = plan

  variables {
    virtual_network_subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-acmebot"
    storage_account = {
      public_network_access_enabled = true
      private_endpoints = {
        blob = {
          subnet_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-network/providers/Microsoft.Network/virtualNetworks/vnet-acmebot/subnets/snet-acmebot"
          subresource_name   = "blob"
        }
      }
    }
  }

  expect_failures = [var.virtual_network_subnet_id]
}

run "workspace_reuse_requires_id" {
  command = plan

  variables {
    log_analytics_workspace = {
      create = false
    }
  }

  expect_failures = [var.log_analytics_workspace]
}

run "workspace_creation_rejects_id" {
  command = plan

  variables {
    log_analytics_workspace = {
      create      = true
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.OperationalInsights/workspaces/log-test"
    }
  }

  expect_failures = [var.log_analytics_workspace]
}

run "storage_selection_requires_id" {
  command = plan

  variables {
    storage_managed_identity = {
      use_user_assigned = true
    }
  }

  expect_failures = [var.storage_managed_identity]
}

run "system_storage_rejects_user_id" {
  command = plan

  variables {
    managed_identities = { user_assigned_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-storage"] }
    storage_managed_identity = {
      use_user_assigned         = false
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-storage"
    }
  }

  expect_failures = [var.storage_managed_identity]
}

run "reserved_acmebot_double_underscore_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "acmebot__VaultBaseUrl" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "reserved_acmebot_colon_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "ACMEBOT:Contacts" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "reserved_storage_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "azurewebjobsstorage" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "reserved_entra_secret_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "Microsoft_PROVIDER_AUTHENTICATION_SECRET" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "reserved_entra_identity_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "override_use_mi_fic_assertion_clientid" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "reserved_oidc_secret_ignores_case" {
  command = plan

  variables {
    additional_app_settings = {
      "custom_oidc_Sso.Provider_AUTHENTICATION_SECRET" = "override"
    }
  }

  expect_failures = [var.additional_app_settings]
}

run "explicit_storage_and_workspace_selection" {
  command = plan

  variables {
    managed_identities = { user_assigned_resource_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-storage"] }
    storage_managed_identity = {
      use_user_assigned         = true
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-storage"
    }
    log_analytics_workspace = {
      create      = false
      resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.OperationalInsights/workspaces/log-test"
    }
  }

  assert {
    condition     = length(azapi_resource.log_analytics_workspace) == 0 && azapi_resource.application_insights[0].body.properties.WorkspaceResourceId == var.log_analytics_workspace.resource_id
    error_message = "Application Insights should reuse the supplied workspace."
  }

  assert {
    condition     = local.storage_authentication_type == "UserAssignedIdentity" && local.function_app_settings["AzureWebJobsStorage__clientId"] == "11111111-1111-1111-1111-111111111111"
    error_message = "Deployment and host storage should use the selected identity even with system identity enabled."
  }
}

run "route53_emits_only_supported_settings" {
  command = plan

  variables {
    additional_app_settings = { CUSTOM_OIDC_LOG_LEVEL = "Info" }
    acmebot = {
      version      = "5.0.1"
      mail_address = "test@example.com"
      vault_uri    = "https://kv-test.vault.azure.net/"
      dns_providers = {
        route_53 = {
          access_key = "test-access"
          secret_key = "test-secret"
        }
      }
    }
  }

  assert {
    condition = (
      local.acmebot_app_settings["Acmebot__Route53__AccessKey"] == "test-access" &&
      local.acmebot_app_settings["Acmebot__Route53__SecretKey"] == "test-secret" &&
      !contains(keys(local.acmebot_app_settings), "Acmebot__Route53__Region")
    )
    error_message = "Route 53 should receive the credentials without the unsupported Region setting."
  }
}

run "key_vault_reference_identity_resource_id_accepts_attached_identity" {
  command = plan

  variables {
    managed_identities = {
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }
    key_vault_reference_identity_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourcegroups/rg-identity/providers/microsoft.managedidentity/userassignedidentities/id-acmebot"
  }

  assert {
    condition     = module.this.resource.body.properties.keyVaultReferenceIdentity == var.key_vault_reference_identity_resource_id
    error_message = "The Function App must use the selected identity for Key Vault references."
  }
}

run "key_vault_reference_identity_resource_id_rejects_guid" {
  command = plan

  variables {
    key_vault_reference_identity_resource_id = "11111111-1111-1111-1111-111111111111"
  }

  expect_failures = [var.key_vault_reference_identity_resource_id]
}

run "key_vault_reference_identity_resource_id_rejects_other_resource_types" {
  command = plan

  variables {
    key_vault_reference_identity_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.KeyVault/vaults/kv-test"
  }

  expect_failures = [var.key_vault_reference_identity_resource_id]
}

run "key_vault_reference_identity_resource_id_requires_selected_identity_to_be_attached" {
  command = plan

  variables {
    managed_identities = {
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-other"
      ]
    }
    key_vault_reference_identity_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
  }

  expect_failures = [var.key_vault_reference_identity_resource_id]
}

run "key_vault_reference_identity_resource_id_requires_attached_identity" {
  command = plan

  variables {
    key_vault_reference_identity_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
  }

  expect_failures = [var.key_vault_reference_identity_resource_id]
}

run "key_vault_reference_identity_resource_id_default" {
  command = plan

  variables {
  }

  assert {
    condition     = module.this.resource.body.properties.keyVaultReferenceIdentity == "SystemAssigned"
    error_message = "The Function App must explicitly select the system-assigned identity for Key Vault references by default."
  }
}

run "key_vault_reference_identity_user_assigned_without_system_assigned" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = false
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }

    storage_managed_identity = {
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
    }

    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "11111111-1111-1111-1111-111111111111"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }

    key_vault_reference_identity_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
  }

  assert {
    condition     = module.this.resource.body.properties.keyVaultReferenceIdentity == var.key_vault_reference_identity_resource_id
    error_message = "The selected user-assigned identity must be used even when the system-assigned identity is disabled."
  }
}

run "key_vault_reference_identity_resource_id_default_no_system_assigned" {
  command = plan

  variables {
    managed_identities = {
      system_assigned = false
      user_assigned_resource_ids = [
        "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
      ]
    }

    storage_managed_identity = {
      user_assigned_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-acmebot"
    }

    acmebot = {
      version                    = "5.0.1"
      mail_address               = "test@example.com"
      vault_uri                  = "https://kv-acmebot-test.vault.azure.net/"
      managed_identity_client_id = "11111111-1111-1111-1111-111111111111"
      dns_providers = {
        azure_dns = {
          subscription_id = "00000000-0000-0000-0000-000000000000"
        }
      }
    }
  }

  assert {
    condition     = module.this.resource.body.properties.keyVaultReferenceIdentity == null
    error_message = "The Function App must not have a Key Vault reference identity when system-assigned identity is disabled."
  }
}
