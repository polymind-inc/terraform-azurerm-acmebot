output "function_app_name" {
  value       = module.acmebot.name
  description = "The name of the Function App."
}

output "function_app_resource_id" {
  value       = module.acmebot.resource_id
  description = "The resource ID of the Function App."
}

output "key_vault_uri" {
  value       = azurerm_key_vault.default.vault_uri
  description = "The URI of the Key Vault where issued certificates are stored."
}

output "user_assigned_identity_principal_id" {
  value       = azurerm_user_assigned_identity.acmebot.principal_id
  description = "The principal ID of the user-assigned identity used by Acmebot and Storage."
}

output "private_endpoints" {
  value       = module.acmebot.private_endpoints
  description = "A map of the Function App private endpoints created by the module."
}

output "storage_account_private_endpoints" {
  value       = module.acmebot.storage_account_private_endpoints
  description = "A map of the Storage Account private endpoints created by the module."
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
