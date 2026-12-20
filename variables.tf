variable "location" {
  description = "Azure region for the identities."
  type        = string
}

variable "resource_group_id" {
  description = "Resource id of the resource group to create the identities in. The name is parsed from it (pass the rg module's ids output)."
  type        = string

  validation {
    condition     = try(provider::azurerm::parse_resource_id(var.resource_group_id).resource_type, "") == "resourceGroups"
    error_message = "resource_group_id must be a resource group id of the form /subscriptions/<sub>/resourceGroups/<name>."
  }
}

variable "tags" {
  description = "Tags applied to every identity (merged with any per-identity tags)."
  type        = map(string)
  default     = {}
}

variable "user_assigned_identities" {
  description = <<DESC
The user-assigned managed identities to create, keyed by identity name.

isolation_scope is None or Regional; unset means None. A Regional identity can be assigned only to
resources in its own region and to global resources. None lets it be assigned in any region.

assignment_restrictions (preview) limits the resources the identity can be assigned to. providers
lists resource provider namespaces (Microsoft.Compute: every type of that provider) or full resource
types (Microsoft.Web/sites: that type only); Azure compares them without case. A wildcard such as
Microsoft.Storage/* is not accepted. azurerm has no argument for it, so the module sets it with an
azapi write after the identity is created, only for identities that set assignment_restrictions.
Leave it unset and the module makes no azapi call. { providers = [] } sends an empty list, which
removes every restriction. Azure refuses a list that leaves out a type the identity is assigned to:
unassign it from those resources first.

federated_credentials (keyed by credential name) set up workload identity federation: an external
OIDC issuer (GitHub Actions, Kubernetes, and so on) exchanges its own token for this identity, no
client secret involved. audience defaults to the standard api://AzureADTokenExchange. Azure requires
the (issuer, subject) pair to be unique across an identity's credentials.

timeouts sets an identity's create, read, update and delete timeouts, and each federated credential
has its own timeouts. Each key left unset uses the provider's default (30 minutes to create, update
and delete, 5 to read).
DESC

  type = map(object({
    tags            = optional(map(string))
    isolation_scope = optional(string)

    assignment_restrictions = optional(object({
      providers = optional(list(string), [])
    }))

    federated_credentials = optional(map(object({
      issuer   = string
      subject  = string
      audience = optional(list(string), ["api://AzureADTokenExchange"])

      timeouts = optional(object({
        create = optional(string)
        read   = optional(string)
        update = optional(string)
        delete = optional(string)
      }), {})
    })), {})

    timeouts = optional(object({
      create = optional(string)
      read   = optional(string)
      update = optional(string)
      delete = optional(string)
    }), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for i in values(var.user_assigned_identities) : contains(["None", "Regional"], coalesce(i.isolation_scope, "None"))])
    error_message = "isolation_scope, when set, must be None or Regional."
  }

  validation {
    condition = alltrue(flatten([
      for i in values(var.user_assigned_identities) : [
        for p in try(i.assignment_restrictions.providers, []) : can(regex("^[A-Za-z0-9]+(\\.[A-Za-z0-9]+)+(/[A-Za-z0-9]+)*$", p))
      ]
    ]))
    error_message = "Every assignment_restrictions.providers entry must be a resource provider namespace (Microsoft.Compute) or a full resource type (Microsoft.Web/sites). Wildcards such as Microsoft.Storage/* are not accepted: name the provider on its own."
  }

  validation {
    condition = alltrue([
      for i in values(var.user_assigned_identities) :
      length(try(i.assignment_restrictions.providers, [])) == length(distinct([for p in try(i.assignment_restrictions.providers, []) : lower(p)]))
    ])
    error_message = "assignment_restrictions.providers lists the same entry twice on one identity (Azure compares the entries without case)."
  }

  validation {
    condition = alltrue(flatten([
      for i in values(var.user_assigned_identities) : [
        for c in values(i.federated_credentials) : c.issuer != "" && c.subject != ""
      ]
    ]))
    error_message = "Every federated credential must set a non-empty issuer and subject."
  }
}

variable "user_assigned_identity_api_version" {
  description = <<-EOT
    api-version for the assignment restrictions write on
    Microsoft.ManagedIdentity/userAssignedIdentities. Defaults to 2025-05-31-preview, the first
    version with assignmentRestrictions and the version Azure CLI 2.90.0 uses for identities. Keep
    it to a version in the azapi provider's embedded schema. The identity itself is created by
    azurerm, at the api-version azurerm chooses.
  EOT
  type        = string
  default     = "2025-05-31-preview"
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}(-preview)?$", var.user_assigned_identity_api_version))
    error_message = "user_assigned_identity_api_version must be an Azure api-version such as 2025-05-31-preview."
  }

  validation {
    condition = (
      try(tonumber(replace(substr(var.user_assigned_identity_api_version, 0, 10), "-", "")), 0) >= 20250531 ||
      alltrue([for i in values(var.user_assigned_identities) : i.assignment_restrictions == null])
    )
    error_message = "assignment_restrictions needs user_assigned_identity_api_version 2025-05-31-preview or later: earlier versions have no assignmentRestrictions property."
  }
}
