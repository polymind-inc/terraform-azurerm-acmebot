terraform {
  required_providers {
    azapi = {
      source = "Azure/azapi"
    }
    modtm = {
      source = "Azure/modtm"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

# Use computed outputs for the entire IDs. A string with a known prefix can
# be inferred to be non-null during plan and would mask the count regression.
resource "terraform_data" "ids" {
  input = {
    storage   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-storage"
    workspace = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test/providers/Microsoft.OperationalInsights/workspaces/log-test"
  }
}

module "under_test" {
  source = "../../.."

  name                          = "func-acmebot-test"
  parent_id                     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-test"
  location                      = "eastus"
  public_network_access_enabled = true
  storage_account               = { public_network_access_enabled = true }

  managed_identities = {
    system_assigned            = true
    user_assigned_resource_ids = [terraform_data.ids.output.storage]
  }

  storage_managed_identity = {
    use_user_assigned         = true
    user_assigned_resource_id = terraform_data.ids.output.storage
  }

  log_analytics_workspace = {
    create      = false
    resource_id = terraform_data.ids.output.workspace
  }

  acmebot = {
    version      = "5.0.1"
    mail_address = "test@example.com"
    vault_uri    = "https://kv-test.vault.azure.net/"
    dns_providers = {
      azure_dns = { subscription_id = "00000000-0000-0000-0000-000000000000" }
    }
  }
}
