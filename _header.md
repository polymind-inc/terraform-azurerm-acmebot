# Azure Acmebot Terraform Module

Deploy Azure Acmebot on Azure Functions Flex Consumption with managed identity
storage access, optional private networking, optional App Service Authentication,
and managed observability resources.

This module uses an AzAPI-first implementation with Azure Verified Module
(AVM)-aligned interface patterns. It is published in the Terraform Registry under
the `azurerm` namespace, but it is not an official Azure Verified Module.

## Usage

Use the module from the Terraform Registry. The following example shows the main
inputs for a private deployment; see the runnable examples for complete
configurations.

> [!IMPORTANT]
> Azure Functions Flex Consumption can return a malformed OneDeploy ARM
> response, so `terraform apply` can fail on the package deployment step even
> when the package is deployed successfully. Until the platform issue is
> resolved, set `skip_package_deployment = true` and deploy the package
> out-of-band as described in [Operations](#operations).

```hcl
module "acmebot" {
  source  = "polymind-inc/acmebot/azurerm"
  version = "1.0.0-preview5"

  name      = "func-acmebot-module"
  parent_id = azurerm_resource_group.default.id
  location  = azurerm_resource_group.default.location
  tags = {
    workload = "acmebot"
  }

  skip_package_deployment = true

  auth_settings = {
    enabled = true
    microsoft_entra = {
      client_id                  = var.client_id
      managed_identity_client_id = azurerm_user_assigned_identity.easy_auth.client_id
      tenant_auth_endpoint       = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
    }
  }

  acmebot = {
    version      = "5.1.6"
    mail_address = "admin@example.com"
    vault_uri    = azurerm_key_vault.default.vault_uri

    dns_providers = {
      azure_dns = {
        subscription_id = data.azurerm_client_config.current.subscription_id
      }
    }
  }

  storage_account = {
    account_replication_type      = "ZRS"
    public_network_access_enabled = false

    private_endpoints = {
      blob = {
        subnet_resource_id = azurerm_subnet.private_endpoints.id
        subresource_name   = "blob"
        private_dns_zone_resource_ids = [
          azurerm_private_dns_zone.storage["blob"].id
        ]
      }
      queue = {
        subnet_resource_id = azurerm_subnet.private_endpoints.id
        subresource_name   = "queue"
        private_dns_zone_resource_ids = [
          azurerm_private_dns_zone.storage["queue"].id
        ]
      }
      table = {
        subnet_resource_id = azurerm_subnet.private_endpoints.id
        subresource_name   = "table"
        private_dns_zone_resource_ids = [
          azurerm_private_dns_zone.storage["table"].id
        ]
      }
    }
  }

  private_endpoints = {
    sites = {
      subnet_resource_id = azurerm_subnet.private_endpoints.id
      private_dns_zone_resource_ids = [
        azurerm_private_dns_zone.sites.id
      ]
    }
  }

  virtual_network_subnet_id = azurerm_subnet.functions.id

  managed_identities = {
    system_assigned            = true
    user_assigned_resource_ids = [azurerm_user_assigned_identity.easy_auth.id]
  }

  depends_on = [azuread_application_federated_identity_credential.easy_auth]

  site_config = {
    vnet_route_all_enabled            = true
    ip_restriction_default_action     = "Deny"
    scm_ip_restriction_default_action = "Deny"
    scm_use_main_ip_restriction       = true
  }

  log_analytics_workspace = {
    retention_in_days = 90
  }

  lock = {
    kind = "CanNotDelete"
  }
}
```

## Examples

All examples use [secretless Microsoft Entra authentication](examples/modules/entra).
The enterprise example requires an explicit certificate operator. The other
examples default to granting the signed-in Entra user the issue and revoke roles.

- [`default`](examples/default) is a public quickstart with no required input variables. Use a test subscription because the workload receives DNS Zone Contributor across the subscription.
- [`complete`](examples/complete) uses private endpoints, VNET integration and a resource lock. It limits DNS Zone Contributor to `dns_resource_group_name`. Set `operator_object_id` to keep the certificate operator independent of the deployment identity.
- [`enterprise`](examples/enterprise) deploys Acmebot into existing subnets and reuses private DNS zones and an Azure Monitor Private Link Scope. It includes private ZIP deployment instructions.

## Authentication

Omit `auth_settings` to leave App Service Authentication unconfigured. To
explicitly disable it, set `auth_settings = { enabled = false }`; no provider
credentials are required in that case.

The Acmebot dashboard requires authentication. The usage snippet above assumes an
existing Entra application with the callback URL
`https://<function-app-name>.azurewebsites.net/.auth/login/aad/callback`.
Restrict sign-in to assigned users on its enterprise application and configure
the [identity and federated credential](#secretless-microsoft-entra-authentication).
For a custom OIDC provider such as Keycloak, use the following configuration.

```hcl
auth_settings = {
  enabled          = true
  default_provider = "keycloak"

  custom_open_id_connect_providers = {
    keycloak = {
      client_id                        = var.keycloak_client_id
      client_secret                    = var.keycloak_client_secret
      well_known_open_id_configuration = "https://sso.example.com/realms/example/.well-known/openid-configuration"
    }
  }
}
```

Entra and custom OIDC providers can be configured together. `default_provider`
selects the login redirect: `microsoft_entra` (the default) selects Entra, and a
custom provider's map key selects that provider. The selected provider must be
configured when authentication is enabled. Custom provider names must be non-empty
and contain only ASCII letters, digits, periods (`.`), and underscores (`_`), so
they can also be used in the generated App Service setting names. Azure does not
support hyphens in [custom OIDC provider names](https://learn.microsoft.com/azure/app-service/configure-authentication-provider-openid-connect).
`microsoft_entra` and `azureactivedirectory` are reserved (case-insensitive) and
cannot be custom provider names. Every configured provider requires its client
ID and issuer/discovery URL, including when authentication is disabled. Custom
OIDC providers require a client secret; Entra requires exactly one of a client
secret and a managed identity client ID.

For client-secret authentication, the module generates
`MICROSOFT_PROVIDER_AUTHENTICATION_SECRET` for Entra and
`CUSTOM_OIDC_<provider-name>_AUTHENTICATION_SECRET` for each custom provider and
wires their references internally. Credentials remain sensitive in app settings
and Terraform state. Only provider names, client IDs, endpoints, and other
non-secret authentication metadata are declassified for AVM's `for_each` use.

### Secretless Microsoft Entra Authentication

For workforce configurations, set
`auth_settings.microsoft_entra.managed_identity_client_id` instead of
`client_secret`. Existing client-secret configurations require no changes.
The module sets `OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID` to the identity's client
ID, points Easy Auth at this setting, and omits
`MICROSOFT_PROVIDER_AUTHENTICATION_SECRET`. Both setting names are reserved and
cannot be supplied through `additional_app_settings`.

Create a user-assigned identity, attach it through
`managed_identities.user_assigned_resource_ids`, and configure the **application
registration** to trust it through a federated identity credential. The identity
and application registration must belong to the same tenant. These resources
are managed by the caller; this module does not require the AzureAD provider.

For example, with an existing `azuread_application.example` and resource group,
create a dedicated identity and its credential in the calling configuration:

```hcl
resource "azurerm_user_assigned_identity" "easy_auth" {
  name                = "id-acmebot-easy-auth"
  location            = azurerm_resource_group.example.location
  resource_group_name = azurerm_resource_group.example.name
}

resource "azuread_application_federated_identity_credential" "easy_auth" {
  application_id = azuread_application.example.id
  display_name   = "acmebot-easy-auth"
  audiences      = ["api://AzureADTokenExchange"]
  issuer         = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
  subject        = azurerm_user_assigned_identity.easy_auth.principal_id
}
```

Add the following arguments to the Acmebot module call, alongside its required
inputs. Preserve any other user-assigned identities that the Function App needs:

```hcl
managed_identities = {
  user_assigned_resource_ids = [azurerm_user_assigned_identity.easy_auth.id]
}

auth_settings = {
  enabled = true
  microsoft_entra = {
    client_id                  = azuread_application.example.client_id
    tenant_auth_endpoint       = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
    managed_identity_client_id = azurerm_user_assigned_identity.easy_auth.client_id
  }
}

depends_on = [azuread_application_federated_identity_credential.easy_auth]
```

The federated credential's `subject` uses the identity's **principal ID**; the
module input uses its **client ID**, not the application registration's client
ID. The module checks that this client ID matches an identity attached to the
Function App, deferring the check until apply when necessary. Easy Auth's
identity selection is independent of `acmebot.managed_identity_client_id` and
`storage_managed_identity`; it does not change either selection. Assign this
dedicated identity only to the Function App that uses this application registration.

This example targets Azure public cloud. See Microsoft's
[federated identity credential instructions](https://learn.microsoft.com/entra/workload-id/workload-identity-federation-config-app-trust-managed-identity)
for cloud-specific issuers and audiences. The
[Easy Auth instructions](https://learn.microsoft.com/azure/app-service/configure-authentication-provider-aad#use-a-managed-identity-instead-of-a-secret)
also prescribe a slot-sticky setting. This module targets Flex Consumption,
which currently does not support deployment slots; it does not configure slot
stickiness. Switching the module to MI stops including the secret app setting
in its configuration. AVM manages app settings through an AzAPI update resource,
so do not rely on omission to delete a previously deployed setting. Verify a
fresh sign-in, then explicitly remove the old secret app setting and the password
on the Entra application. Secrets also remain in historical Terraform state
snapshots until those snapshots are removed through your state retention process.

### Migrating Existing Authentication Settings

This is a breaking input change. Rename `auth_settings.active_directory` to
`auth_settings.microsoft_entra`, move the former `auth_settings_client_secret`
value into that object's `client_secret`, and remove the old top-level input:

```hcl
auth_settings = {
  enabled = true
  microsoft_entra = {
    client_id            = var.client_id
    client_secret        = var.client_secret
    tenant_auth_endpoint = var.tenant_auth_endpoint
  }
}
```

Existing Entra configurations can omit `default_provider`; the module translates
its default `microsoft_entra` to Azure's `azureactivedirectory` internally.

Terraform 1.12 or later is now required. The existing module and current AVM
dependencies rely on null-safe logical evaluation and write-only attributes
that are unavailable with the former Terraform 1.10 minimum.

### Upgrading from preview4

Remove `acmebot.dns_providers.route_53.region`. Acmebot does not consume this
setting. Remove any reserved keys from `additional_app_settings`, including
case variants and generated custom OIDC secret names. The minimum AzAPI version
is now 2.12.0, matching the AVM dependencies.

The new workspace and Storage identity selectors are optional. Existing callers
with known resource IDs can continue to omit them. The complete example now
requires `dns_resource_group_name`. Both examples deploy the package separately.
The module still deploys the package by default.

## Design Notes

### Core Inputs

- `name` is the Function App name. It must be 2-60 characters, contain only
  letters, numbers, and hyphens, and start and end with a letter or number.
- `parent_id` is the AVM-aligned deployment scope input and must be the resource
  ID of an existing resource group.
- `acmebot.version` must target a published Acmebot v5 or later package. The
  validation checks the version format, but an unpublished package version fails
  during deployment.
- Acmebot workload settings are grouped under `acmebot`, including ACME account
  settings, Key Vault target, DNS provider configuration, webhook configuration,
  and External Account Binding.

### Security and Identity

- Secret inputs are marked as sensitive, but they are still stored in Terraform
  state when used to configure the Function App.
- `AzureWebJobsStorage` and Flex Consumption deployment storage use managed
  identity. By default, the module uses the Function App system-assigned identity.
- The selected Storage identity receives Storage Blob Data Owner, Storage Queue
  Data Contributor, and Storage Table Data Contributor on the module-created
  Storage Account.
- To make Acmebot use a user-assigned identity, attach it through
  `managed_identities.user_assigned_resource_ids` and set
  `acmebot.managed_identity_client_id`.
- The module does not grant Acmebot access to Key Vault or DNS. Assign the
  Acmebot identity Key Vault Certificates Officer on the target Key Vault, and
  DNS Zone Contributor (for `azure_dns`) or Private DNS Zone Contributor (for
  `azure_private_dns`) on the zones or their resource group.
- Storage Account shared key authorization is disabled by default. Blob versioning,
  change feed, soft delete, Entra-first portal auth, and infrastructure encryption
  are enabled by default.

### Networking

- The module is private by default: Function App and Storage Account public
  network access default to disabled.
- The default example enables public access and requires Entra sign-in. The
  complete example also restricts ingress to a private endpoint.
- When `virtual_network_subnet_id` is set, configure Storage private endpoints so
  the Function App can reach its Storage Account through Private Endpoint.
- When Storage public access is disabled, configure `blob`, `queue`, and `table`
  private endpoints.
- The Flex Consumption VNET integration subnet cannot host private endpoints, so
  use a separate subnet for private endpoints.
- `acmebot.use_system_name_server` controls whether Acmebot uses the platform DNS
  resolver instead of Google Public DNS for ACME challenge verification.

### Operations

- Azure Functions Flex Consumption can return a [malformed OneDeploy ARM
  response](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/4),
  causing `azapi_resource.deployment` to fail even when the package is
  deployed successfully. Set `skip_package_deployment = true` to omit OneDeploy
  from Terraform and deploy the package out-of-band. `export_api_key` must remain
  `false` in this mode because Terraform cannot order the host key lookup after
  an external deployment.
- After `terraform apply`, run these commands from either example directory in
  Bash with Azure CLI signed in to the deployment subscription. In your own root
  configuration, expose `module.acmebot.resource_id` and the package version as
  outputs named `function_app_resource_id` and `acmebot_version`. Repeat the
  deployment when changing the package version.

  ```bash
  app_id=$(terraform output -raw function_app_resource_id)
  version=$(terraform output -raw acmebot_version)
  package="https://github.com/polymind-inc/acmebot/releases/download/v${version}/acmebot.zip"
  az rest --method PUT \
    --url "https://management.azure.com${app_id}/extensions/onedeploy?api-version=2025-03-01" \
    --body "{\"properties\":{\"type\":\"zip\",\"packageUri\":\"${package}\",\"remoteBuild\":false}}"
  ```

- The CLI can also report a response parsing error. Check the deployment logs
  and verify that the operator can sign in to the dashboard and list DNS zones
  before retrying. The complete example requires private network access.
- Set `log_analytics_workspace.resource_id` and/or
  `application_insights.resource_id` to reuse existing monitoring resources.
- When `application_insights.resource_id` comes from a resource created in the
  same Terraform operation, set `application_insights.create = false` so the
  module can determine resource counts during planning.

  ```hcl
  application_insights = {
    create      = false
    resource_id = azapi_resource.application_insights.id
  }
  ```

- When creating a workspace alongside this module for a new Application Insights
  component, set `log_analytics_workspace.create = false`. When keeping the
  system identity and attaching a new Storage identity in the same plan, set
  `storage_managed_identity.use_user_assigned = true`. These flags let Terraform
  plan before Azure assigns the IDs.

  ```hcl
  log_analytics_workspace = {
    create      = false
    resource_id = azurerm_log_analytics_workspace.example.id
  }

  managed_identities = {
    system_assigned            = true
    user_assigned_resource_ids = [azurerm_user_assigned_identity.storage.id]
  }

  storage_managed_identity = {
    use_user_assigned         = true
    user_assigned_resource_id = azurerm_user_assigned_identity.storage.id
  }
  ```

- Child resources inherit `var.tags` by default and support child-specific tag
  overrides where Azure supports tags.
- Child resource settings can be overridden with `storage_account`,
  `deployment_container`, `service_plan`, `log_analytics_workspace`, and
  `application_insights`.
- AVM-style `lock`, `managed_identities`, `role_assignments`, and
  `private_endpoints` inputs can apply resource locks, managed identities, RBAC
  assignments, and Private Endpoints to the Function App.

### Compliance Considerations

This module can support technical controls for information security frameworks
such as ISO/IEC 27001, but it does not provide or guarantee certification by
itself. ISO/IEC 27001 certification depends on the consumer's ISMS scope, risk
assessment, operating procedures, evidence collection, and independent audit.

Microsoft Azure services undergo independent third-party audits for ISO/IEC
27001. See the
[Azure ISO/IEC 27001 compliance documentation](https://learn.microsoft.com/azure/compliance/offerings/offering-iso-27001)
for current Microsoft audit scope, reports, and customer responsibility
guidance.

For a security-focused deployment baseline, start from the
[`complete`](examples/complete) example and keep the following controls enabled
or implemented in the surrounding platform:

- Disable public network access for the Function App, Storage Account, and Key
  Vault; use Private Endpoints and private DNS for data-plane access.
- Use managed identities and RBAC for Azure resource access; avoid long-lived
  secrets where the upstream Acmebot provider supports identity-based access.
- Enable App Service Authentication and require the appropriate Microsoft Entra
  users, groups, or app roles for administrative access.
- Send application, platform, and resource diagnostic logs to Log Analytics or a
  central SIEM with retention aligned to the organization's audit policy.
- Protect Terraform state with encryption, least-privilege access, versioning,
  and operational controls because sensitive application settings are stored in
  state.
- Apply organization-level guardrails such as Azure Policy regulatory
  compliance initiatives, Microsoft Defender for Cloud, privileged access
  management, periodic access reviews, incident response procedures, and backup
  or recovery testing.
