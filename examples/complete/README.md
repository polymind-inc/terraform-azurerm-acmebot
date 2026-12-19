# Complete Example

This example deploys Acmebot with private networking, App Service Authentication,
and separate managed identities for the workload and Easy Auth. It creates its
own resource group, virtual network, subnets, private DNS zones, and private endpoints.

It demonstrates:

- A dedicated virtual network with a Flex Consumption VNET integration subnet
  delegated to `Microsoft.App/environments`.
- A separate private endpoint subnet for Key Vault, Storage, and the Function
  App.
- Private DNS zone groups for the Function App and Storage Account private
  endpoints.
- Public network access disabled on the Function App, Storage Account, and Key
  Vault.
- A user-assigned managed identity used by both Acmebot and `AzureWebJobsStorage`,
  with Key Vault Certificates Officer and DNS Zone Contributor role assignments.
- App Service Authentication backed by a Microsoft Entra application, with its
  own managed identity and federated credential.
- Zone-redundant Storage, 90-day Log Analytics retention, and a `CanNotDelete`
  lock on the Function App.

## Deploy

> [!IMPORTANT]
> Use a fresh deployment for this preview. Applying over preview4 can replace
> the Entra application, service principal and role IDs, losing consent and
> assignments. The Function App lock can also block removal of the old OneDeploy
> extension. Review the plan before applying to any existing environment.

Use an Azure subscription with public Azure DNS zones in an existing resource
group. The deployment principal needs permission to create resources and Azure
role assignments, register Entra applications, create service principals and
federated credentials, and assign app roles to users.

Replace `admin@example.com` in [main.tf](main.tf) with your ACME contact address.
Create a local `terraform.tfvars` file. The only required variable is
`dns_resource_group_name`. Choose a resource group containing only the public
DNS zones that Acmebot should manage.

```hcl
dns_resource_group_name = "rg-dns"

# Recommended for production and required when Terraform runs as an application.
operator_object_id = "11111111-1111-1111-1111-111111111111"
```

For interactive use, omit `operator_object_id` to assign both roles to the
signed-in Entra user. Changing the user running Terraform then changes the
operator on the next apply. For production, set a stable operator explicitly.
When deploying with a service principal or managed identity, supply the object
ID of the Entra **user** who will operate the dashboard. The roles accept users
and groups only.

The [Entra configuration](../modules/entra) requires assignment to sign in.
It grants the operator both `Acmebot.IssueCertificate` and
`Acmebot.RevokeCertificate`. A dedicated user-assigned identity handles Easy
Auth without a client secret. The workload has DNS Zone Contributor on the
specified resource group.

```bash
terraform init
terraform apply
```

### Grant admin consent before sign-in

This application [requires assignment](https://learn.microsoft.com/entra/identity-platform/howto-restrict-your-app-to-a-set-of-users),
so operators cannot consent for themselves. Terraform creates the application
and role assignments. A tenant administrator must grant consent separately.

1. Run `terraform output -raw entra_application_client_id`.
2. In the Microsoft Entra admin center, open **Entra ID > App registrations >
   All applications** and find the registration by that application ID.
3. Under **API permissions**, review the delegated Microsoft Graph sign-in
   scopes (`openid`, `profile`, `email`). Have an authorized administrator
   [grant admin consent](https://learn.microsoft.com/entra/identity/enterprise-apps/grant-admin-consent)
   for the tenant and verify the granted status.

### Deploy and verify Acmebot

Follow the [package deployment
instructions](../../README.md#operations) from this directory to deploy
Acmebot with Azure CLI. Repeat that step after changing `local.acmebot_version`.
Open the URL from `terraform output -raw dashboard_url`, sign in as the assigned
operator, and check that the expected DNS zones appear.

Access the dashboard from a network connected to the VNET with private DNS resolution.

## Notes

- The VNET integration subnet must be at least `/27`, delegated to
  `Microsoft.App/environments`, and separate from the private endpoint subnet.
- Ensure the `Microsoft.App` resource provider is registered in the subscription.
- Key Vault, Storage, and the Function App are reachable only through private
  endpoints after deployment.
- Terraform performs only control-plane operations during `apply`, so the machine
  running Terraform does not need private data-plane access to the VNET.
- The `CanNotDelete` lock on the Function App is removed automatically by the
  module during `terraform destroy`.

## Cleanup

The AzureRM provider refuses to delete a resource group that still contains
resources. If `terraform destroy` stops at the resource group, inspect the
remaining resources in `rg-acmebot-complete`. Application Insights can leave
an automatically created **Failure Anomalies** smart detector alert rule.
In Azure Monitor, open **Alerts > Alert rules**, check the rule's scope and
delete it only if it belongs to the retired example. Run `terraform destroy`
again. Keep the deletion guard enabled if other resources remain.
