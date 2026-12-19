mock_provider "azapi" {}
mock_provider "modtm" {}
mock_provider "random" {}

run "plan" {
  command = plan

  module {
    source = "./tests/fixtures/storage-and-workspace-unknown"
  }
}
