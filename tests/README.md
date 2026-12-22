# Tests

## Unit tests

Run the suite with Terraform 1.12 and the CI version. Mock providers let you
test without Azure credentials.

- Check input validation, reserved settings, Route 53 settings and OneDeploy
  selection, including the host key export restriction.
- Verify that the first plan succeeds with computed resource IDs, client IDs
  and secrets. Check identity postconditions with a mocked apply.
- Exercise Entra and custom OIDC separately and together, omitted and disabled
  authentication, invalid credentials, and independent Easy Auth, Acmebot and
  Storage identities.

```bash
terraform init -backend=false -test-directory=tests/unit
terraform test -test-directory=tests/unit
```

## End-to-end tests

Run these manual checks for the [release candidate](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/58).
Record the commit, `terraform version` (including providers), package versions
and results. Keep state, raw plans, keys and tenant details private.

1. Use isolated deployments of [default](../examples/default) and
   [complete](../examples/complete). Default grants subscription-wide DNS
   access. For complete, specify a dedicated operator and a test DNS resource
   group. Set `acmebot.acme_endpoint` in both module calls to a staging ACME
   directory before applying. The default endpoint is production.
2. Follow each example's consent and separate package deployment steps.
   Verify an assigned operator can sign in and an unassigned user cannot.
   Confirm default uses the system identity for Storage. For complete, check
   private DNS resolution, blocked public ingress and the DNS role scope.
3. Issue and renew a certificate in a test zone. Check for a new Key Vault
   certificate version and removal of the DNS challenge records.
4. After Azure settles, run `terraform plan -detailed-exitcode`. Expect 0.
   Exit 1 indicates an error. For exit 2, inspect the proposed actions.
   For [#54](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/54),
   distinguish an external change to `hidden-link: /app-insights-resource-id`
   from a planned update or replacement of `module.acmebot.module.this.azapi_resource.this`.
   Repeat after changing the package version and redeploying.
5. In a separate fresh copy of default, set `skip_package_deployment = false` to test
   [OneDeploy](https://github.com/polymind-inc/terraform-azurerm-acmebot/issues/4).
   Skip the manual package step. On both initial apply and version update,
   record the Terraform result and independently verify the running package
   version before retrying. Repeat the plan check.
6. Destroy each test deployment and verify lock and role assignment removal.
   Check for remaining Failure Anomalies alerts using the
   [complete cleanup procedure](../examples/complete#cleanup).
