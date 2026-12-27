<!-- BEGIN_TF_DOCS -->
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
> By default, Terraform provisions the infrastructure and skips package
> deployment. [Deploy Acmebot separately](#operations) after the first apply
> and whenever you change `acmebot.version`. If upgrading from preview5,
> [review the new default](#from-preview5) before applying.

```hcl
module "acmebot" {
  source  = "polymind-inc/acmebot/azurerm"
  version = "1.0.0"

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

## Upgrading to 1.0.0

### From preview5

**`skip_package_deployment` now defaults to `true` instead of `false`.**
Explicit settings keep their behavior. If you omitted the setting in preview5,
choose one of these options before upgrading.

- **Deploy separately (default).** Keep `export_api_key = false` and update
  consumers of the now-null `api_key` output. [Deploy the package](#operations)
  after the first apply and whenever you change `acmebot.version`.
- **Keep OneDeploy.** Set `skip_package_deployment = false`. This is required
  for `export_api_key = true`. See [Operations](#operations) for a known
  OneDeploy issue.

Pin the module to `1.0.0`, run `terraform init` and review `terraform plan`.
Switching to separate deployment schedules removal of the OneDeploy extension
(`azapi_resource.deployment[0]`) if tracked in state. A Function App
`CanNotDelete` lock can block removal.

### From preview4

Remove `acmebot.dns_providers.route_53.region`. Acmebot does not consume this
setting. Remove any reserved keys from `additional_app_settings`, including
case variants and generated custom OIDC secret names. The minimum AzAPI version
is now 2.12.0, matching the AVM dependencies.

If your workspace and Storage identity IDs are known at plan time, you can
omit the new selectors. The complete example requires `dns_resource_group_name`.
Review its [upgrade warning](examples/complete#deploy) and the
[preview5 migration steps](#from-preview5).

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

- Public network access is disabled by default for the Function App and
  Storage Account.
- Configure `blob`, `queue` and `table` private endpoints when Storage public
  access is disabled or `virtual_network_subnet_id` is set. Use a separate
  subnet because the Flex Consumption integration subnet cannot host private
  endpoints.
- `acmebot.use_system_name_server` controls whether Acmebot uses the platform DNS
  resolver instead of Google Public DNS for ACME challenge verification.

### Operations

- With Terraform-managed deployment, a [malformed OneDeploy response](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/4)
  can cause `terraform apply` to fail even after Azure deploys the package.
  Separate deployment avoids this failure but requires `export_api_key = false`
  because Terraform cannot schedule the key lookup after an external deployment.
- For [enterprise](examples/enterprise#deploy-an-approved-zip), deploy the
  approved ZIP from a private runner. For default and complete, sign in to
  the target subscription with Azure CLI and run the following Bash commands
  from the example directory after `terraform apply`. For your own configuration,
  expose `module.acmebot.resource_id` and the package version as outputs named
  `function_app_resource_id` and `acmebot_version`.

  ```bash
  app_id=$(terraform output -raw function_app_resource_id)
  version=$(terraform output -raw acmebot_version)
  package="https://github.com/polymind-inc/acmebot/releases/download/v${version}/acmebot.zip"
  az rest --method PUT \
    --url "https://management.azure.com${app_id}/extensions/onedeploy?api-version=2025-03-01" \
    --body "{\"properties\":{\"type\":\"zip\",\"packageUri\":\"${package}\",\"remoteBuild\":false}}"
  ```

- Azure CLI can return exit code 0 with a non-JSON response warning. Check
  deployment history and the registered functions before retrying. Verify
  that the operator can sign in to the dashboard and list DNS zones.
  The complete example requires private network access for dashboard checks.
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

<!-- markdownlint-disable MD033 -->
## Requirements

The following requirements are needed by this module:

- <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) (>= 1.12.0, < 2.0.0)

- <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) (>= 2.12.0, < 3.0.0)

- <a name="requirement_modtm"></a> [modtm](#requirement\_modtm) (~> 0.3)

- <a name="requirement_random"></a> [random](#requirement\_random) (>= 3.5.0, < 4.0.0)

## Providers

The following providers are used by this module:

- <a name="provider_azapi"></a> [azapi](#provider\_azapi) (>= 2.12.0, < 3.0.0)

- <a name="provider_random"></a> [random](#provider\_random) (>= 3.5.0, < 4.0.0)

## Resources

The following resources are used by this module:

- [azapi_resource.application_insights](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) (resource)
- [azapi_resource.deployment](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) (resource)
- [azapi_resource.log_analytics_workspace](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) (resource)
- [azapi_resource.storage_account_function_app_role_assignment](https://registry.terraform.io/providers/Azure/azapi/latest/docs/resources/resource) (resource)
- [random_string.deployment_container_suffix](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/string) (resource)
- [azapi_resource.application_insights](https://registry.terraform.io/providers/Azure/azapi/latest/docs/data-sources/resource) (data source)
- [azapi_resource.function_app_identity](https://registry.terraform.io/providers/Azure/azapi/latest/docs/data-sources/resource) (data source)
- [azapi_resource.storage_user_assigned_identity](https://registry.terraform.io/providers/Azure/azapi/latest/docs/data-sources/resource) (data source)
- [azapi_resource_action.function_host_keys](https://registry.terraform.io/providers/Azure/azapi/latest/docs/data-sources/resource_action) (data source)

<!-- markdownlint-disable MD013 -->
## Required Inputs

The following input variables are required:

### <a name="input_acmebot"></a> [acmebot](#input\_acmebot)

Description: Controls Acmebot workload configuration. This object is sensitive because DNS provider credentials, webhook URLs, and external account binding secrets are passed to the Function App as application settings and stored in Terraform state.

- `version` - (Required) The Acmebot package version to deploy. Must be a Semantic Versioning 2.0.0 version, such as `5.1.6`, `5.1.6-beta.1`, or `5.1.6+build.5`, and must match a published release. Pick an existing version from the [Acmebot releases](https://github.com/polymind-inc/acmebot/releases) (use the release tag without the leading `v`, which maps to the `acmebot.zip` asset under `v<version>`); validation only checks the format, so an unpublished version fails at deploy time. This module requires the Flex Consumption package layout published under `v5` and later.
- `mail_address` - (Required) The email address for the ACME account, without the `mailto:` prefix.
- `vault_uri` - (Required) The Key Vault URI where issued certificates are stored.
- `acme_endpoint` - (Optional) The certification authority ACME endpoint. Defaults to Let's Encrypt production.
- `environment` - (Optional) The Azure environment name. Defaults to `AzureCloud`. Set `AzureChinaCloud` or `AzureUSGovernment` explicitly for sovereign cloud deployments.
- `webhook_url` - (Optional) The webhook URL where Acmebot sends notifications.
- `preferred_chain` - (Optional) Preferred issuer chain name when the ACME CA offers alternate chains.
- `preferred_profile` - (Optional) Preferred ACME profile when the CA advertises profiles.
- `renew_before_expiry` - (Optional) Number of days before certificate expiry when scheduled renewal should run. Defaults to `30`.
- `use_system_name_server` - (Optional) Whether Acmebot uses the system DNS resolver instead of Google Public DNS for challenge verification. Defaults to `true` when `virtual_network_subnet_id` is set or `environment` is a sovereign cloud, and `false` otherwise. Set explicitly to override.
- `app_role_required` - (Optional) Whether additional app role assignment is required during Microsoft Entra authentication. Defaults to `false`.
- `managed_identity_client_id` - (Optional) The client ID of the user-assigned managed identity Acmebot should use. When set, the identity must also be attached through `managed_identities.user_assigned_resource_ids`; the client ID is checked against the attached identities after the Function App is created.
- `external_account_binding` - (Optional) External Account Binding settings for ACME providers that require account binding.
- `dns_providers` - (Optional) DNS provider settings for Acmebot. Supported providers are `akamai`, `azure_dns`, `azure_private_dns`, `cloudflare`, `custom_dns`, `dns_made_easy`, `gandi_live_dns`, `go_daddy`, `google_dns`, `ionos_dns`, `ovh`, `power_dns`, `regfish`, `route_53`, `trans_ip`, and `united_domains`.

Type:

```hcl
object({
    version                    = string
    mail_address               = string
    vault_uri                  = string
    acme_endpoint              = optional(string, "https://acme-v02.api.letsencrypt.org/directory")
    environment                = optional(string, "AzureCloud")
    webhook_url                = optional(string, null)
    preferred_chain            = optional(string, null)
    preferred_profile          = optional(string, null)
    renew_before_expiry        = optional(number, 30)
    use_system_name_server     = optional(bool, null)
    app_role_required          = optional(bool, false)
    managed_identity_client_id = optional(string, null)
    external_account_binding = optional(object({
      key_id    = string
      hmac_key  = string
      algorithm = optional(string, "HS256")
    }), null)
    dns_providers = optional(object({
      akamai = optional(object({
        host          = string
        client_token  = string
        client_secret = string
        access_token  = string
      }), null)
      azure_dns = optional(object({
        subscription_id = string
      }), null)
      azure_private_dns = optional(object({
        subscription_id = string
      }), null)
      cloudflare = optional(object({
        api_token = string
      }), null)
      custom_dns = optional(object({
        endpoint            = string
        api_key             = string
        api_key_header_name = optional(string, "X-Api-Key")
        propagation_seconds = optional(number, 180)
      }), null)
      dns_made_easy = optional(object({
        api_key    = string
        secret_key = string
      }), null)
      gandi_live_dns = optional(object({
        api_key = string
      }), null)
      go_daddy = optional(object({
        api_key    = string
        api_secret = string
      }), null)
      google_dns = optional(object({
        key_file64 = string
      }), null)
      ionos_dns = optional(object({
        api_key = string
      }), null)
      ovh = optional(object({
        endpoint           = optional(string, "https://eu.api.ovh.com/1.0/")
        application_key    = string
        application_secret = string
        consumer_key       = string
      }), null)
      power_dns = optional(object({
        endpoint  = string
        api_key   = string
        server_id = optional(string, "localhost")
      }), null)
      regfish = optional(object({
        api_key = string
      }), null)
      route_53 = optional(object({
        access_key = string
        secret_key = string
      }), null)
      trans_ip = optional(object({
        customer_name    = string
        private_key_name = string
      }), null)
      united_domains = optional(object({
        api_key = string
      }), null)
    }), {})
  })
```

### <a name="input_location"></a> [location](#input\_location)

Description: Azure region to create resources.

Type: `string`

### <a name="input_name"></a> [name](#input\_name)

Description: The name of the Function App.

Type: `string`

### <a name="input_parent_id"></a> [parent\_id](#input\_parent\_id)

Description: The fully-qualified resource group resource ID where resources will be deployed.

Type: `string`

## Optional Inputs

The following input variables are optional (have default values):

### <a name="input_additional_app_settings"></a> [additional\_app\_settings](#input\_additional\_app\_settings)

Description: Additional Function App settings. Reserved keys are matched case-insensitively. These include the prefixes `Acmebot__`, `Acmebot:`, and `AzureWebJobsStorage`, the keys `MICROSOFT_PROVIDER_AUTHENTICATION_SECRET` and `OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID`, and the pattern `CUSTOM_OIDC_<name>_AUTHENTICATION_SECRET`.

Type: `map(string)`

Default: `{}`

### <a name="input_application_insights"></a> [application\_insights](#input\_application\_insights)

Description: Controls the Application Insights component connected to the Function App.

- `create` - (Optional) Whether this module creates the Application Insights component. By default, this is inferred from `resource_id`. Set this to `false` when `resource_id` is unknown until apply.
- `resource_id` - (Optional) The resource ID of an existing Application Insights component. When set, this module does not create an Application Insights component.
- `name` - (Optional) The name of the Application Insights component. When unset, the module generates a CAF-aligned name using the `appi` prefix.
- `tags` - (Optional) Tags to apply to the module-created Application Insights component. When unset, `var.tags` is inherited.

Type:

```hcl
object({
    create      = optional(bool, null)
    resource_id = optional(string, null)
    name        = optional(string, null)
    tags        = optional(map(string), null)
  })
```

Default: `{}`

### <a name="input_auth_settings"></a> [auth\_settings](#input\_auth\_settings)

Description: Controls App Service Authentication for the Function App. Provider credentials are sensitive and stored in Terraform state. The module generates authentication app settings and their references internally.

- `enabled` - (Required) Whether App Service Authentication is enabled.
- `default_provider` - (Optional) The default authentication provider. Defaults to `microsoft_entra`. Possible values are `microsoft_entra` or the name of a custom OpenID Connect provider.
- `microsoft_entra.client_id` - (Required when `microsoft_entra` is set) The Microsoft Entra application client ID.
- `microsoft_entra.client_secret` - (Optional) The Microsoft Entra application client secret. Set exactly one of this and `managed_identity_client_id` when `microsoft_entra` is configured.
- `microsoft_entra.managed_identity_client_id` - (Optional) The client ID of an attached user-assigned managed identity used by Easy Auth instead of a client secret. The application registration must trust this identity through a federated identity credential. Independent of the Acmebot and Storage identity selections. Supported for workforce configurations.
- `microsoft_entra.tenant_auth_endpoint` - (Required when `microsoft_entra` is set) The tenant-specific Microsoft Entra authorization endpoint.
- `custom_open_id_connect_providers.<key>` - (Required for each custom provider) A non-empty provider name containing only ASCII letters, digits, periods (`.`), and underscores (`_`). Hyphens are not supported. `microsoft_entra` and `azureactivedirectory` are reserved (case-insensitive).
- `custom_open_id_connect_providers.<key>.client_id` - (Required for each custom provider) The custom OpenID Connect application client ID.
- `custom_open_id_connect_providers.<key>.client_secret` - (Required for each custom provider) The custom OpenID Connect application client secret.
- `custom_open_id_connect_providers.<key>.well_known_open_id_configuration` - (Required for each custom provider) The well-known OpenID Connect configuration URL for the custom provider.

Type:

```hcl
object({
    enabled          = bool
    default_provider = optional(string, "microsoft_entra")

    microsoft_entra = optional(object({
      client_id                  = string
      client_secret              = optional(string, null)
      managed_identity_client_id = optional(string, null)
      tenant_auth_endpoint       = string
    }), null)

    custom_open_id_connect_providers = optional(map(object({
      client_id                        = string
      client_secret                    = string
      well_known_open_id_configuration = string
    })), {})
  })
```

Default: `null`

### <a name="input_deployment_container"></a> [deployment\_container](#input\_deployment\_container)

Description: Controls the Storage Container used by the Function App deployment package.

- `name` - (Optional) The name of the Storage Container. When unset, the module generates a CAF-aligned name with a random suffix to avoid collisions.

Type:

```hcl
object({
    name = optional(string, null)
  })
```

Default: `{}`

### <a name="input_enable_telemetry"></a> [enable\_telemetry](#input\_enable\_telemetry)

Description: Whether to enable telemetry for all Azure Verified Modules (AVM) used by this module. Defaults to `false`.

When enabled, the Storage Account and Web Site modules create subscription-scoped ARM deployments. The deployment identity needs `Microsoft.Resources/deployments/read`, `Microsoft.Resources/deployments/write`, and `Microsoft.Resources/deployments/delete` at subscription scope. Missing permissions can cause `terraform apply` to fail. Web Site telemetry can also produce plan changes on every run, even when the infrastructure is unchanged.

Type: `bool`

Default: `false`

### <a name="input_export_api_key"></a> [export\_api\_key](#input\_export\_api\_key)

Description: Whether to read and export the default function host key as output. Requires `skip_package_deployment = false`.

Type: `bool`

Default: `false`

### <a name="input_instance_memory_in_mb"></a> [instance\_memory\_in\_mb](#input\_instance\_memory\_in\_mb)

Description: Memory size in MB for Flex Consumption instances. Supported values are 512, 2048, and 4096. Defaults to 2048.

Type: `number`

Default: `2048`

### <a name="input_key_vault_reference_identity_resource_id"></a> [key\_vault\_reference\_identity\_resource\_id](#input\_key\_vault\_reference\_identity\_resource\_id)

Description: The resource ID of an attached user-assigned managed identity to use for Key Vault references. When null, the module selects the system-assigned identity if enabled; otherwise it omits the setting, which does not clear a previously configured identity.

Type: `string`

Default: `null`

### <a name="input_lock"></a> [lock](#input\_lock)

Description: Controls the Resource Lock configuration for the Function App.

- `kind` - (Required) The lock kind. Possible values are `CanNotDelete` and `ReadOnly`.
- `name` - (Optional) The lock name. If not specified, a name will be generated based on the `kind` value.

Type:

```hcl
object({
    kind = string
    name = optional(string, null)
  })
```

Default: `null`

### <a name="input_log_analytics_workspace"></a> [log\_analytics\_workspace](#input\_log\_analytics\_workspace)

Description: Controls the Log Analytics workspace used by Application Insights.

- `create` - (Optional) Whether to create a workspace for a new Application Insights component. Inferred from `resource_id` by default. Set to `false` when supplying an ID unknown until apply. An existing Application Insights component already has a workspace.
- `resource_id` - (Optional) The resource ID of an existing Log Analytics workspace to use for Application Insights. When set, this module does not create a workspace.
- `name` - (Optional) The name of the Log Analytics workspace. When unset, the module generates a CAF-aligned name using the `log` prefix.
- `retention_in_days` - (Optional) The workspace retention period in days when the module creates the workspace. Defaults to `30`.
- `tags` - (Optional) Tags to apply to the module-created Log Analytics workspace. When unset, `var.tags` is inherited.

Type:

```hcl
object({
    create            = optional(bool)
    resource_id       = optional(string, null)
    name              = optional(string, null)
    retention_in_days = optional(number, 30)
    tags              = optional(map(string), null)
  })
```

Default: `{}`

### <a name="input_managed_identities"></a> [managed\_identities](#input\_managed\_identities)

Description: Controls the Managed Identity configuration on the Function App. A system-assigned managed identity is enabled by default and is used for Storage when `storage_managed_identity.user_assigned_resource_id` is unset. It is also used for Key Vault references when `key_vault_reference_identity_resource_id` is unset. A user-assigned managed identity can also be attached and selected by Acmebot with `acmebot.managed_identity_client_id`, and selected for Storage with `storage_managed_identity.user_assigned_resource_id`.

- `system_assigned` - (Optional) Whether to enable a system-assigned managed identity. Defaults to `true`. Can be `false` only when Storage and Acmebot are both configured to use an attached user-assigned managed identity.
- `user_assigned_resource_ids` - (Optional) A set of user-assigned managed identity resource IDs to attach to the Function App.

Type:

```hcl
object({
    system_assigned            = optional(bool, true)
    user_assigned_resource_ids = optional(set(string), [])
  })
```

Default:

```json
{
  "system_assigned": true
}
```

### <a name="input_maximum_instance_count"></a> [maximum\_instance\_count](#input\_maximum\_instance\_count)

Description: Maximum scale-out instance count for the Function App. Defaults to 10.

Type: `number`

Default: `10`

### <a name="input_private_endpoints"></a> [private\_endpoints](#input\_private\_endpoints)

Description: A map of private endpoints to create for the Function App. The map key is deliberately arbitrary to avoid issues where map keys may be unknown at plan time.

- `name` - (Optional) The name of the private endpoint. One will be generated if not set.
- `subnet_resource_id` - (Required) The resource ID of the subnet where the private endpoint will be created.
- `subresource_name` - (Optional) The Function App subresource name. Defaults to `sites`.
- `private_dns_zone_group_name` - (Optional) The private DNS zone group name. Defaults to `default`.
- `private_dns_zone_resource_ids` - (Optional) A set of private DNS zone resource IDs to associate with the private endpoint.
- `application_security_group_associations` - (Optional) A map of application security group resource IDs to associate with the private endpoint.
- `private_service_connection_name` - (Optional) The private service connection name. One will be generated if not set.
- `network_interface_name` - (Optional) The private endpoint network interface name.
- `location` - (Optional) The private endpoint location. Defaults to `var.location`.
- `resource_group_name` - (Optional) The private endpoint resource group name. Defaults to the parent resource group.
- `lock` - (Optional) The lock to apply to this private endpoint. When unset, `var.lock` is inherited.
- `tags` - (Optional) Tags to apply to this private endpoint. When unset, `var.tags` is inherited.
- `ip_configurations` - (Optional) A map of static IP configurations for the private endpoint.
- `role_assignments` - (Optional) A map of role assignments to create on this private endpoint.

Type:

```hcl
map(object({
    name                                    = optional(string, null)
    subnet_resource_id                      = string
    subresource_name                        = optional(string, "sites")
    private_dns_zone_group_name             = optional(string, "default")
    private_dns_zone_resource_ids           = optional(set(string), [])
    application_security_group_associations = optional(map(string), {})
    private_service_connection_name         = optional(string, null)
    network_interface_name                  = optional(string, null)
    location                                = optional(string, null)
    resource_group_name                     = optional(string, null)
    lock = optional(object({
      kind = string
      name = optional(string, null)
    }), null)
    tags = optional(map(string), null)
    ip_configurations = optional(map(object({
      name               = string
      private_ip_address = string
    })), {})
    role_assignments = optional(map(object({
      role_definition_id_or_name             = string
      principal_id                           = string
      description                            = optional(string, null)
      skip_service_principal_aad_check       = optional(bool, false)
      condition                              = optional(string, null)
      condition_version                      = optional(string, null)
      delegated_managed_identity_resource_id = optional(string, null)
      principal_type                         = optional(string, null)
    })), {})
  }))
```

Default: `{}`

### <a name="input_private_endpoints_manage_dns_zone_group"></a> [private\_endpoints\_manage\_dns\_zone\_group](#input\_private\_endpoints\_manage\_dns\_zone\_group)

Description: Whether to manage private DNS zone groups for private endpoints with this module. If false, private DNS records must be managed externally.

Type: `bool`

Default: `true`

### <a name="input_public_network_access_enabled"></a> [public\_network\_access\_enabled](#input\_public\_network\_access\_enabled)

Description: Whether public network access is enabled for the Function App. Defaults to `false`.

Type: `bool`

Default: `null`

### <a name="input_role_assignments"></a> [role\_assignments](#input\_role\_assignments)

Description: A map of role assignments to create on the Function App. The map key is deliberately arbitrary to avoid issues where map keys may be unknown at plan time.

- `role_definition_id_or_name` - (Required) The role definition ID or role definition name to assign.
- `principal_id` - (Required) The principal ID to assign the role to.
- `description` - (Optional) The role assignment description.
- `skip_service_principal_aad_check` - (Optional) Whether to skip the Microsoft Entra service principal check. Defaults to `false`.
- `condition` - (Optional) The role assignment condition.
- `condition_version` - (Optional) The role assignment condition version. Possible value is `2.0`.
- `delegated_managed_identity_resource_id` - (Optional) The delegated managed identity resource ID for cross-tenant scenarios.
- `principal_type` - (Optional) The principal type. Possible values are `User`, `Group`, and `ServicePrincipal`.

Type:

```hcl
map(object({
    role_definition_id_or_name             = string
    principal_id                           = string
    description                            = optional(string, null)
    skip_service_principal_aad_check       = optional(bool, false)
    condition                              = optional(string, null)
    condition_version                      = optional(string, null)
    delegated_managed_identity_resource_id = optional(string, null)
    principal_type                         = optional(string, null)
  }))
```

Default: `{}`

### <a name="input_service_plan"></a> [service\_plan](#input\_service\_plan)

Description: Controls the App Service Plan used by the Function App.

- `name` - (Optional) The name of the App Service Plan. When unset, the module generates a CAF-aligned name using the `asp` prefix.
- `zone_redundant` - (Optional) Whether the App Service Plan is zone redundant. Defaults to `false`. For Flex Consumption (`FC1`), zone redundancy is only available in Azure regions that advertise the `FCZONEREDUNDANCY` capability; leave this `false` in unsupported regions.
- `tags` - (Optional) Tags to apply to the App Service Plan. When unset, `var.tags` is inherited.

Type:

```hcl
object({
    name           = optional(string, null)
    zone_redundant = optional(bool, false)
    tags           = optional(map(string), null)
  })
```

Default: `{}`

### <a name="input_site_config"></a> [site\_config](#input\_site\_config)

Description: App Service site configuration values exposed by this module. The networking and IP restriction fields follow the AVM App Service interface shape.

- `ip_restriction_default_action` - (Optional) The default action for main site IP restrictions. Possible values are `Allow` and `Deny`. Defaults to `Deny`.
- `ip_restriction` - (Optional) A list of main site IP restriction rules.
- `scm_ip_restriction_default_action` - (Optional) The default action for SCM site IP restrictions. Possible values are `Allow` and `Deny`. Defaults to `Deny`.
- `scm_ip_restriction` - (Optional) A list of SCM site IP restriction rules.
- `scm_use_main_ip_restriction` - (Optional) Whether SCM uses the main site IP restrictions. Defaults to `true`.
- `vnet_route_all_enabled` - (Optional) Whether all outbound traffic is routed through the integrated virtual network. Defaults to `true` when `virtual_network_subnet_id` is set, otherwise `false`.

Type:

```hcl
object({
    ip_restriction_default_action = optional(string, null)
    ip_restriction = optional(list(object({
      action                    = optional(string, "Allow")
      ip_address                = optional(string, null)
      name                      = optional(string, null)
      priority                  = optional(number, 65000)
      service_tag               = optional(string, null)
      virtual_network_subnet_id = optional(string, null)
      headers = optional(object({
        x_azure_fdid      = optional(list(string), null)
        x_fd_health_probe = optional(list(string), null)
        x_forwarded_for   = optional(list(string), null)
        x_forwarded_host  = optional(list(string), null)
      }), null)
    })), [])
    scm_ip_restriction_default_action = optional(string, null)
    scm_ip_restriction = optional(list(object({
      action                    = optional(string, "Allow")
      ip_address                = optional(string, null)
      name                      = optional(string, null)
      priority                  = optional(number, 65000)
      service_tag               = optional(string, null)
      virtual_network_subnet_id = optional(string, null)
      headers = optional(object({
        x_azure_fdid      = optional(list(string), null)
        x_fd_health_probe = optional(list(string), null)
        x_forwarded_for   = optional(list(string), null)
        x_forwarded_host  = optional(list(string), null)
      }), null)
    })), [])
    scm_use_main_ip_restriction = optional(bool, null)
    vnet_route_all_enabled      = optional(bool, null)
  })
```

Default: `{}`

### <a name="input_skip_package_deployment"></a> [skip\_package\_deployment](#input\_skip\_package\_deployment)

Description: Defaults to `true`. Deploy the Acmebot package separately after initial provisioning and each package version change. Set to `false` to let Terraform deploy through OneDeploy. A malformed OneDeploy response can cause `terraform apply` to fail even when Azure deploys the package successfully.

Type: `bool`

Default: `true`

### <a name="input_storage_account"></a> [storage\_account](#input\_storage\_account)

Description: Controls the Storage Account used by the Function App deployment package.

- `name` - (Optional) The name of the Storage Account. When unset, the module generates a deterministic globally unique name.
- `account_replication_type` - (Optional) The replication type for the Storage Account. Possible values are `LRS`, `GRS`, `RAGRS`, `ZRS`, `GZRS`, and `RAGZRS`. Defaults to `LRS`.
- `default_to_oauth_authentication` - (Optional) Whether Azure portal data-plane access defaults to Microsoft Entra authorization. Defaults to `true`.
- `infrastructure_encryption_enabled` - (Optional) Whether infrastructure encryption is enabled. Defaults to `true`.
- `public_network_access_enabled` - (Optional) Whether public network access is enabled for the Storage Account. Defaults to `false`. Set it to `true` for public deployments, or configure `virtual_network_subnet_id` with `blob`/`queue`/`table` private endpoints for private deployments.
- `shared_access_key_enabled` - (Optional) Whether Shared Key authorization is enabled. Defaults to `false`; `AzureWebJobsStorage` uses managed identity.
- `blob_properties` - (Optional) Blob service properties. Defaults enable blob versioning, change feed, blob soft delete, and container soft delete with 30-day retention.
- `network_rules` - (Optional) Storage firewall rules. Defaults to `null` to leave public-network reachability controlled by `public_network_access_enabled`; set an object to configure selected networks.
- `private_endpoints` - (Optional) A map of private endpoints to create for the Storage Account. When `virtual_network_subnet_id` is set, configure at least one endpoint so the Function App can access storage through Private Endpoint. The map key is deliberately arbitrary to avoid issues where map keys may be unknown at plan time.
- `private_endpoints.name` - (Optional) The name of the private endpoint. One will be generated if not set.
- `private_endpoints.subnet_resource_id` - (Required) The resource ID of the subnet where the private endpoint will be created. This must be different from the Flex Consumption VNET integration subnet.
- `private_endpoints.subresource_name` - (Required) The Storage Account subresource name. Possible values are `blob`, `queue`, `table`, `file`, `web`, and `dfs`.
- `private_endpoints.private_dns_zone_group_name` - (Optional) The private DNS zone group name. Defaults to `default`.
- `private_endpoints.private_dns_zone_resource_ids` - (Optional) A set of private DNS zone resource IDs to associate with the private endpoint.
- `private_endpoints.application_security_group_associations` - (Optional) A map of application security group resource IDs to associate with the private endpoint.
- `private_endpoints.private_service_connection_name` - (Optional) The private service connection name. One will be generated if not set.
- `private_endpoints.network_interface_name` - (Optional) The private endpoint network interface name.
- `private_endpoints.location` - (Optional) The private endpoint location. Defaults to `var.location`.
- `private_endpoints.resource_group_name` - (Optional) The private endpoint resource group name. Defaults to the parent resource group.
- `private_endpoints.lock` - (Optional) The lock to apply to this private endpoint. When unset, no lock is applied.
- `private_endpoints.tags` - (Optional) Tags to apply to the private endpoint. When unset, `var.tags` is inherited.
- `private_endpoints.ip_configurations` - (Optional) A map of static IP configurations for the private endpoint.
- `private_endpoints.role_assignments` - (Optional) A map of role assignments to create on this private endpoint.
- `tags` - (Optional) Tags to apply to the Storage Account. When unset, `var.tags` is inherited.

Type:

```hcl
object({
    name                              = optional(string, null)
    account_replication_type          = optional(string, "LRS")
    default_to_oauth_authentication   = optional(bool, true)
    infrastructure_encryption_enabled = optional(bool, true)
    public_network_access_enabled     = optional(bool, null)
    shared_access_key_enabled         = optional(bool, false)
    blob_properties = optional(object({
      change_feed = optional(object({
        enabled           = optional(bool)
        retention_in_days = optional(number)
      }))
      container_delete_retention_policy = optional(object({
        allow_permanent_delete = optional(bool)
        days                   = optional(number)
        enabled                = optional(bool)
      }))
      delete_retention_policy = optional(object({
        allow_permanent_delete = optional(bool)
        days                   = optional(number)
        enabled                = optional(bool)
      }))
      restore_policy = optional(object({
        days    = optional(number)
        enabled = bool
      }))
      versioning_enabled = optional(bool)
      }), {
      change_feed = {
        enabled           = true
        retention_in_days = 30
      }
      container_delete_retention_policy = {
        enabled = true
        days    = 30
      }
      delete_retention_policy = {
        enabled = true
        days    = 30
      }
      versioning_enabled = true
    })
    network_rules = optional(object({
      bypass                     = optional(set(string), ["AzureServices"])
      default_action             = optional(string, "Deny")
      ip_rules                   = optional(set(string), [])
      virtual_network_subnet_ids = optional(set(string), [])
      private_link_access = optional(list(object({
        endpoint_resource_id = string
        endpoint_tenant_id   = optional(string)
      })), null)
    }), null)
    private_endpoints = optional(map(object({
      name                                    = optional(string, null)
      subnet_resource_id                      = string
      subresource_name                        = string
      private_dns_zone_group_name             = optional(string, "default")
      private_dns_zone_resource_ids           = optional(set(string), [])
      application_security_group_associations = optional(map(string), {})
      private_service_connection_name         = optional(string, null)
      network_interface_name                  = optional(string, null)
      location                                = optional(string, null)
      resource_group_name                     = optional(string, null)
      lock = optional(object({
        kind = string
        name = optional(string, null)
      }), null)
      tags = optional(map(string), null)
      ip_configurations = optional(map(object({
        name               = string
        private_ip_address = string
      })), {})
      role_assignments = optional(map(object({
        role_definition_id_or_name             = string
        principal_id                           = string
        description                            = optional(string, null)
        skip_service_principal_aad_check       = optional(bool, false)
        condition                              = optional(string, null)
        condition_version                      = optional(string, null)
        delegated_managed_identity_resource_id = optional(string, null)
        principal_type                         = optional(string, null)
      })), {})
    })), {})
    tags = optional(map(string), null)
  })
```

Default: `{}`

### <a name="input_storage_managed_identity"></a> [storage\_managed\_identity](#input\_storage\_managed\_identity)

Description: Controls the managed identity used by `AzureWebJobsStorage` and Flex Consumption deployment storage.

- `use_user_assigned` - (Optional) Whether to use a user-assigned identity for Storage. Inferred from `user_assigned_resource_id` by default. Set to `true` when the ID is unknown until apply and the system-assigned identity is also enabled.
- `user_assigned_resource_id` - (Optional) The resource ID of an attached user-assigned managed identity. When unset, the Function App uses its system-assigned managed identity for Storage. The module always configures `AzureWebJobsStorage__credential = managedidentity`; when this value is set, it also sets `AzureWebJobsStorage__clientId` from this identity and configures Flex deployment storage with `UserAssignedIdentity`.

Type:

```hcl
object({
    use_user_assigned         = optional(bool)
    user_assigned_resource_id = optional(string, null)
  })
```

Default: `{}`

### <a name="input_tags"></a> [tags](#input\_tags)

Description: (Optional) Tags of the resource.

Type: `map(string)`

Default: `null`

### <a name="input_virtual_network_subnet_id"></a> [virtual\_network\_subnet\_id](#input\_virtual\_network\_subnet\_id)

Description: Existing subnet resource ID to use for VNET integration.

Type: `string`

Default: `null`
## Outputs

The following outputs are exported:

### <a name="output_api_key"></a> [api\_key](#output\_api\_key)

Description: Created Default Functions API Key. Null unless export\_api\_key is enabled.

### <a name="output_name"></a> [name](#output\_name)

Description: The name of the Function App.

### <a name="output_private_endpoints"></a> [private\_endpoints](#output\_private\_endpoints)

Description: A map of the Function App private endpoints created.

### <a name="output_resource"></a> [resource](#output\_resource)

Description: The Function App resource.

### <a name="output_resource_id"></a> [resource\_id](#output\_resource\_id)

Description: The resource ID of the Function App.

### <a name="output_storage_account_name"></a> [storage\_account\_name](#output\_storage\_account\_name)

Description: The name of the Storage Account.

### <a name="output_storage_account_private_endpoints"></a> [storage\_account\_private\_endpoints](#output\_storage\_account\_private\_endpoints)

Description: A map of the Storage Account private endpoints created.

### <a name="output_storage_account_resource_id"></a> [storage\_account\_resource\_id](#output\_storage\_account\_resource\_id)

Description: The resource ID of the Storage Account.

### <a name="output_system_assigned_mi_principal_id"></a> [system\_assigned\_mi\_principal\_id](#output\_system\_assigned\_mi\_principal\_id)

Description: The principal ID of the system-assigned managed identity. Null when the system-assigned identity is disabled.

## Modules

The following Modules are called:

### <a name="module_serverfarm"></a> [serverfarm](#module\_serverfarm)

Source: Azure/avm-res-web-serverfarm/azurerm

Version: ~> 2.0

### <a name="module_storage"></a> [storage](#module\_storage)

Source: Azure/avm-res-storage-storageaccount/azurerm

Version: ~> 0.11.0

### <a name="module_this"></a> [this](#module\_this)

Source: Azure/avm-res-web-site/azurerm

Version: ~> 0.25.0

## License

This project is licensed under the [MIT License](https://github.com/polymind-inc/terraform-azurerm-acmebot/blob/master/LICENSE)
<!-- END_TF_DOCS -->