terraform {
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

variable "operator_object_id" {
  type        = string
  description = "Object ID of the certificate operator. Defaults to the signed-in Entra user."
  default     = null
}

variable "suffix" {
  type = string
}

variable "function_app_name" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

data "azuread_client_config" "current" {}

locals {
  issuer = "https://login.microsoftonline.com/${data.azuread_client_config.current.tenant_id}/v2.0"
}

resource "random_uuid" "user_impersonation" {}
resource "random_uuid" "app_role_issue" {}
resource "random_uuid" "app_role_revoke" {}

# Microsoft Entra application backing App Service Authentication.
resource "azuread_application" "default" {
  display_name    = "Acmebot ${var.suffix}"
  identifier_uris = ["api://acmebot-${var.suffix}"]
  owners          = [data.azuread_client_config.current.object_id]

  # Declare delegated sign-in scopes for administrator review and consent.
  required_resource_access {
    resource_app_id = "00000003-0000-0000-c000-000000000000" # Microsoft Graph

    resource_access {
      id   = "37f7f235-527c-4136-accd-4a02d197296e" # openid
      type = "Scope"
    }

    resource_access {
      id   = "14dad69e-099b-42c9-810b-d002981feec1" # profile
      type = "Scope"
    }

    resource_access {
      id   = "64a6cdd6-aab1-4aaf-94b8-3cc8405e90d0" # email
      type = "Scope"
    }
  }

  api {
    requested_access_token_version = 2

    oauth2_permission_scope {
      admin_consent_description  = "Allow the application to access Acmebot on behalf of the signed-in user."
      admin_consent_display_name = "Access Acmebot"
      enabled                    = true
      id                         = random_uuid.user_impersonation.result
      type                       = "User"
      user_consent_description   = "Allow the application to access Acmebot on your behalf."
      user_consent_display_name  = "Access Acmebot"
      value                      = "user_impersonation"
    }
  }

  app_role {
    allowed_member_types = ["User"]
    description          = "Allow issuing and renewing certificates"
    display_name         = "Acmebot.IssueCertificate"
    enabled              = true
    value                = "Acmebot.IssueCertificate"
    id                   = random_uuid.app_role_issue.result
  }

  app_role {
    allowed_member_types = ["User"]
    description          = "Allow revoking certificates"
    display_name         = "Acmebot.RevokeCertificate"
    enabled              = true
    value                = "Acmebot.RevokeCertificate"
    id                   = random_uuid.app_role_revoke.result
  }

  web {
    redirect_uris = ["https://${var.function_app_name}.azurewebsites.net/.auth/login/aad/callback"]

    implicit_grant {
      access_token_issuance_enabled = false
      id_token_issuance_enabled     = true
    }
  }
}

resource "azuread_service_principal" "default" {
  client_id = azuread_application.default.client_id
  owners    = [data.azuread_client_config.current.object_id]

  app_role_assignment_required = true
}

resource "azuread_app_role_assignment" "operator" {
  for_each = {
    issue  = random_uuid.app_role_issue.result
    revoke = random_uuid.app_role_revoke.result
  }

  app_role_id         = each.value
  principal_object_id = var.operator_object_id != null ? var.operator_object_id : data.azuread_client_config.current.object_id
  resource_object_id  = azuread_service_principal.default.object_id
}

# This identity only authenticates Easy Auth to Entra. It has no DNS or vault roles.
resource "azurerm_user_assigned_identity" "easy_auth" {
  name                = "id-acmebot-auth-${var.suffix}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azuread_application_federated_identity_credential" "easy_auth" {
  application_id = azuread_application.default.id
  display_name   = "acmebot-easy-auth"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = local.issuer
  subject        = azurerm_user_assigned_identity.easy_auth.principal_id
}

output "identity_resource_id" {
  value = azurerm_user_assigned_identity.easy_auth.id
}

output "auth_settings" {
  value = {
    enabled = true
    microsoft_entra = {
      client_id                  = azuread_application.default.client_id
      tenant_auth_endpoint       = local.issuer
      managed_identity_client_id = azurerm_user_assigned_identity.easy_auth.client_id
    }
  }

  depends_on = [
    azuread_application_federated_identity_credential.easy_auth,
    azuread_app_role_assignment.operator,
  ]
}
