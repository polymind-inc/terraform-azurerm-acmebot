# Tests

## Unit tests

Unit tests use the native `terraform test` framework with mocked providers. They cover variable validation, plan-time wiring, and identity postconditions with a mocked apply, and do not require Azure credentials.

The Storage and Log Analytics fixture passes fully computed resource IDs to the
module while the system-assigned identity remains enabled. It guards against
unknown resource counts on the first plan. The variable tests also cover selector
conflicts, case-insensitive reserved settings and Route 53 app settings.

Authentication coverage includes Entra-only, custom-OIDC-only, combined providers,
omitted settings, explicit disablement, invalid provider selection and credentials,
and sensitive client secrets that are unknown until apply. Secretless Entra
coverage includes MI app-setting wiring, coexistence with custom OIDC, independent
Acmebot/Storage identities, exclusive credential selection, UUID validation,
attached-identity validation, reserved settings, and an MI client ID unknown until
apply. Run the suite with
Terraform 1.12 as well as the CI version to check null guards and AVM `for_each`
compatibility at the supported minimum version.

```bash
terraform init -backend=false -test-directory=tests/unit
terraform test -test-directory=tests/unit
```

## End-to-end tests

End-to-end tests are not yet automated. Follow the [default](../examples/default)
or [complete](../examples/complete) example, including the separate package
deployment step. Verify operator sign-in and DNS zone discovery, then run
`terraform plan -detailed-exitcode` and check for exit code 0.
