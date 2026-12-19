# Enterprise example

Deploy Acmebot into an existing Azure network. Use the [complete example](../complete)
if you want Terraform to create the virtual network, subnets and private DNS zones.

This example creates a workload resource group, a Flex Consumption function
app, storage, Key Vault, five private endpoints, Application Insights and a
Log Analytics workspace. It adds DNS zone groups to the endpoints and links
both monitoring resources to an existing Azure Monitor Private Link Scope
(AMPLS). The platform team manages routing, access rules, DNS forwarding,
Azure Policy and the shared monitoring network.

## Prerequisites

Use a single Azure public cloud subscription for the workload, network,
public DNS resource group and AMPLS. Set `location` to the region of the
existing subnets. Choose a region supporting Flex Consumption and ZRS storage.

| Input | Existing infrastructure |
| --- | --- |
| `network.functions_subnet_id` | Dedicated Flex Consumption subnet delegated to `Microsoft.App/environments`, /27 or larger |
| `network.private_endpoints_subnet_id` | Separate subnet with at least five free addresses for the app, Key Vault, Blob, Queue and Table |
| `private_dns_zone_ids` | Five private DNS zones listed in [terraform.tfvars.example](terraform.tfvars.example) |
| `monitor_scope` | Name and resource group of an AMPLS with a reachable private endpoint and working DNS |
| `dns_resource_group_name` | Resource group containing only the public Azure DNS zones Acmebot should manage |

## Network requirements

Acmebot uses [DNS-01 validation](https://letsencrypt.org/docs/challenge-types/#dns-01-challenge).
Let's Encrypt checks a public TXT record. It needs no inbound connection to
the function app. With split DNS, make sure the system resolver used by
Acmebot can also see the public challenge records.

Review these flows with the network team. Additional platform and identity
dependencies depend on your environment.

| Source | Destination | Port | Purpose |
| --- | --- | --- | --- |
| Functions | `acme-v02.api.letsencrypt.org` | TCP 443 | Issue and renew certificates |
| Functions | `management.azure.com` | TCP 443 | List Azure DNS zones and manage challenge records |
| Functions | Configured DNS resolvers | TCP/UDP 53 | Resolve private endpoints and verify TXT records |
| Functions | Key Vault private endpoint | TCP 443 | Manage certificates |
| Functions | Blob, Queue and Table private endpoints | TCP 443 | Functions runtime, deployment package and ACME state |
| Functions | Azure Monitor private endpoint | TCP 443 | Send telemetry |
| Operator | Function App private endpoint | TCP 443 | Open the dashboard |
| Operator and Easy Auth | `login.microsoftonline.com` | TCP 443 | Sign in with Microsoft Entra ID |
| Private deployment runner | Function App SCM endpoint | TCP 443 | Deploy the approved ZIP |

- Configure private DNS links or forwarding for the app, SCM, vault, storage
  and monitoring endpoints. The five endpoints created here use dynamic IPs.
- To filter private endpoint traffic with network security groups (NSGs),
  [enable NSG policies on the private endpoint subnet](https://learn.microsoft.com/azure/private-link/disable-private-endpoint-network-policy).
  [App Service access restrictions](https://learn.microsoft.com/azure/app-service/overview-private-endpoint)
  do not apply to traffic through a private endpoint.
- Use a [Private Only AMPLS](https://learn.microsoft.com/azure/azure-monitor/logs/private-link-design)
  for ingestion and queries. Review endpoint overrides and other members
  before sharing a scope. Use a dedicated scope and DNS design if workloads
  must be isolated. This example leaves shared scope settings unchanged.

## Identity and permissions

The deployment principal needs permissions to create workload resources,
assign Azure roles, join the subnets and private DNS zones, and link resources
to AMPLS. The [Entra module](../modules/entra) also creates an application,
service principal, federated credential and app role assignments. Set
`operator_object_id` to the Entra user who will issue and revoke certificates.

The function app uses four user-assigned identities.

| Identity | Purpose |
| --- | --- |
| Acmebot | Key Vault Certificates Officer on the vault and DNS Zone Contributor on the public DNS resource group |
| Storage | Runtime and package storage without shared keys |
| Easy Auth | Microsoft Entra sign-in without a client secret |
| Monitoring | Monitoring Metrics Publisher on Application Insights for Functions host telemetry |

Public access is disabled on the app, storage and vault. Both monitoring
resources disable public ingestion, public queries and local authentication.
The Functions host uses the monitoring identity for Microsoft Entra
authentication. Acmebot 5.1.6 does not pass a credential to the .NET
Worker's Azure Monitor exporter. Application Insights can therefore reject
telemetry sent directly by the Worker when local authentication is disabled.

## Deploy

Copy the sample values to `$HOME/enterprise.tfvars` outside the repository. Replace all
IDs, addresses and names. Set `operator_object_id` to an Entra user who should
receive both issue and revoke roles. Use a protected Terraform backend.

Sign in to Azure CLI and replace `<subscription-id>` with the target subscription
ID so Terraform and Azure CLI use the same subscription. Saved plans can
contain sensitive values. This Bash example keeps the plan in a private
directory outside the checkout and removes it on exit.

```bash
(
  set -eu
  export ARM_SUBSCRIPTION_ID="<subscription-id>"
  az account set --subscription "$ARM_SUBSCRIPTION_ID"

  umask 077
  plan_dir=$(mktemp -d "$HOME/acmebot.XXXXXXXX")
  trap 'rm -f "$plan_dir/enterprise.tfplan" && rmdir "$plan_dir"' EXIT
  terraform init
  terraform plan -var-file="$HOME/enterprise.tfvars" -out="$plan_dir/enterprise.tfplan"
  terraform apply "$plan_dir/enterprise.tfplan"
)
```

Follow the [admin consent steps](../complete/README.md#grant-admin-consent-before-sign-in)
from this directory before signing in.

## Deploy an approved ZIP

Terraform skips package deployment. From a private runner with Azure CLI
signed into the target subscription, obtain the prebuilt Acmebot ZIP matching
`terraform output -raw acmebot_version` from the internal artifact repository.
Verify its SHA-256 against a separately approved digest. Run the following
in Bash with Terraform outputs available and repeat on each package upgrade.

```bash
set -eu
printf '%s  %s\n' "${APPROVED_SHA256:?}" acmebot.zip | sha256sum --check -
az functionapp deployment source config-zip \
  --resource-group "$(terraform output -raw resource_group_name)" \
  --name "$(terraform output -raw function_app_name)" \
  --src acmebot.zip --build-remote false
```

This [Flex Consumption deployment](https://learn.microsoft.com/azure/azure-functions/flex-consumption-how-to)
uses a local ZIP without passing a GitHub release URL to Azure.

## Verify

1. From the private runner, confirm the app and SCM names resolve to the
   same private IP. Verify that public access is blocked.
2. Open the URL from `terraform output -raw dashboard_url` as the assigned
   operator and confirm the expected DNS zones are listed.
3. Issue and renew a test certificate. Check the vault certificate version,
   DNS challenge and firewall logs.
4. Confirm Functions host telemetry reaches Application Insights with local
   authentication disabled. Check Worker telemetry separately. Missing Worker
   telemetry alone does not indicate a failed deployment with Acmebot 5.1.6
   (see [Identity and permissions](#identity-and-permissions)).

For an offline plan with mocked providers, run
`terraform test -var-file=terraform.tfvars.example` after initialization.
