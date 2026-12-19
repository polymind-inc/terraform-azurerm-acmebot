variable "location" {
  description = "Azure region of the existing subnets."
  type        = string
  nullable    = false
}

variable "operator_object_id" {
  type        = string
  description = "Object ID of the Entra user granted both certificate roles."
  nullable    = false

  validation {
    condition     = can(regex("(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.operator_object_id))
    error_message = "operator_object_id must be an Entra user object ID in UUID format."
  }
}

variable "dns_resource_group_name" {
  type        = string
  description = "Existing resource group containing the public Azure DNS zones in this subscription."
  nullable    = false

  validation {
    condition     = length(trimspace(var.dns_resource_group_name)) > 0
    error_message = "dns_resource_group_name must name an existing DNS resource group."
  }
}

variable "mail_address" {
  type        = string
  description = "ACME account contact email address."
  nullable    = false
}

variable "network" {
  description = "Existing subnets for Flex Consumption integration and private endpoints."
  type = object({
    functions_subnet_id         = string
    private_endpoints_subnet_id = string
  })
  nullable = false

  validation {
    condition     = lower(var.network.functions_subnet_id) != lower(var.network.private_endpoints_subnet_id)
    error_message = "Use separate subnets for Functions integration and private endpoints."
  }
}

variable "private_dns_zone_ids" {
  description = "Existing private DNS zone resource IDs for the app, storage and vault."
  type = object({
    sites = string
    blob  = string
    queue = string
    table = string
    vault = string
  })
  nullable = false
}

variable "monitor_scope" {
  description = "Existing Azure Monitor Private Link Scope for the workspace and Application Insights."
  type = object({
    name                = string
    resource_group_name = string
  })
  nullable = false
}
