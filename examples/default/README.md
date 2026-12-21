# Default Example

This example exposes the Function App and Storage Account over public networks
and requires Microsoft Entra authentication for the dashboard. The system-assigned
identity accesses Storage, Key Vault and Azure DNS. For private networking, use
the [complete example](../complete).

## Deploy

> [!WARNING]
> This quickstart grants the Function App's system-assigned identity DNS Zone
> Contributor on the entire subscription. Use an isolated test subscription.
> The [complete example](../complete) limits the grant to one resource group.

Sign in as an Entra user in a subscription with public Azure DNS zones.
The user needs permission to create resources and Azure
role assignments, register Entra applications, create service principals and
federated credentials, and assign app roles to users.

Replace `admin@example.com` in [main.tf](main.tf) with your ACME contact address.
No input variables are required.

The [Entra configuration](../modules/entra) requires assignment to sign in.
It grants the user running Terraform both `Acmebot.IssueCertificate` and
`Acmebot.RevokeCertificate`. A dedicated user-assigned identity handles Easy
Auth without a client secret. For automated deployments, use the complete
example with an explicit operator.

```bash
terraform init
terraform apply
```

### Grant admin consent before sign-in

A tenant administrator must [grant consent](../complete/README.md#grant-admin-consent-before-sign-in)
for the delegated Microsoft Graph scopes (`openid`, `profile`, `email`).
Run the linked instructions from this directory to use this deployment's
application ID.

### Deploy and verify Acmebot

Follow the [package deployment
instructions](../../README.md#operations) from this directory to deploy
Acmebot with Azure CLI. Repeat that step after changing `local.acmebot_version`.
Open the URL from `terraform output -raw dashboard_url`, sign in as the assigned
operator, and check that the expected DNS zones appear.
