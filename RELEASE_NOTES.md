# v1.0.0

## Changes since v1.0.0-preview5

- **`skip_package_deployment` now defaults to `true` instead of `false`.**
  Explicit settings keep their behavior.
- The [enterprise example](examples/enterprise) uses existing subnets, private
  DNS zones and an Azure Monitor Private Link Scope. It deploys an approved
  ZIP from a private runner.
- The examples use Acmebot 5.1.6. Upgrading the module leaves your configured
  package version unchanged.
- The complete example fixes a recurring subnet update by matching Azure's
  delegation action for `Microsoft.App/environments`.
- The Function App now sets the Application Insights `hidden-link` tag so
  opening the app in the Azure portal no longer causes Terraform to remove it.

## Requirements and migration

Use Terraform 1.12 or later in the 1.x series and AzAPI 2.12 or later in the
2.x series. Choose a published Acmebot v5 or later package. The examples use
AzureRM 5.x and AzureAD 3.x and require administrator consent for Entra sign-in.

### Upgrading from preview5

If you omitted `skip_package_deployment`, [deploy the package separately](README.md#operations)
after the first apply and each version change. Keep `export_api_key = false`
and update consumers of the now-null `api_key` output. To retain OneDeploy
or use `export_api_key = true`, set `skip_package_deployment = false`.

[Review the plan before applying](README.md#from-preview5). Switching to
separate deployment removes the OneDeploy extension if tracked in state.
A Function App `CanNotDelete` lock can block removal.

### Earlier previews

Review the [authentication changes](README.md#migrating-existing-authentication-settings)
and [preview4 steps](README.md#from-preview4). Applying the complete example
over preview4 can replace the Entra application, service principal and role IDs.

## Known issues

- [OneDeploy (#4)](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/4)
  can cause Terraform to report an apply failure after Azure successfully
  deploys the package. This occurred on both initial deployment and update
  during Azure validation.
- [Application Insights tags (#54)](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/54)
  can appear in Terraform's report of external changes. Check the proposed
  Function App actions before concluding that Terraform will modify or
  replace it. A recurring update has not been confirmed.
