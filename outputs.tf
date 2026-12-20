# Every output that hands an identity to another resource waits for the assignment restrictions
# write as well as for the identity, so nothing can assign an identity before its restriction is in
# force. For an identity with no assignment_restrictions there is nothing to wait for.
output "assignment_restrictions" {
  description = "Map of identity name to the resource providers and resource types it can be assigned to, as Azure returns them. An empty list means no restriction; null means the identity leaves assignment_restrictions unset, so the module does not read it."
  value = {
    for k in keys(azurerm_user_assigned_identity.this) : k => try(tolist(azapi_update_resource.assignment_restrictions[k].output.properties.assignmentRestrictions.providers), null)
  }
}

output "client_ids" {
  description = "Map of identity name to the client (application) id (what workloads authenticate as)."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => i.client_id }
  depends_on  = [azapi_update_resource.assignment_restrictions]
}

output "federated_credential_ids" {
  description = "Map of \"identity|credential\" to federated credential id."
  value       = { for k, c in azurerm_federated_identity_credential.this : k => c.id }
}

output "federated_credentials" {
  description = "The federated credentials, keyed \"identity|credential\": each one's id, name, identity id, issuer, subject and audience."
  value = {
    for k, c in azurerm_federated_identity_credential.this : k => {
      id                        = c.id
      name                      = c.name
      user_assigned_identity_id = c.user_assigned_identity_id
      issuer                    = c.issuer
      subject                   = c.subject
      audience                  = c.audience
    }
  }
}

output "ids" {
  description = "Map of identity name to resource id."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => i.id }
  depends_on  = [azapi_update_resource.assignment_restrictions]
}

output "ids_zipmap" {
  description = "Map of identity name to { name, id }, for easy composition with other modules."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => { name = i.name, id = i.id } }
  depends_on  = [azapi_update_resource.assignment_restrictions]
}

output "names" {
  description = "Map of identity name to name (convenience passthrough)."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => i.name }
}

output "principal_ids" {
  description = "Map of identity name to the service principal object id (what RBAC assignments target)."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => i.principal_id }
  depends_on  = [azapi_update_resource.assignment_restrictions]
}

output "resource_group_name" {
  description = "The resource group the identities live in, parsed from resource_group_id."
  value       = local.rg_name
}

output "tenant_ids" {
  description = "Map of identity name to the tenant id the identity belongs to."
  value       = { for k, i in azurerm_user_assigned_identity.this : k => i.tenant_id }
}

output "user_assigned_identities" {
  description = "The identities, keyed by name. Full resource objects (all attributes)."
  value       = azurerm_user_assigned_identity.this
  depends_on  = [azapi_update_resource.assignment_restrictions]
}
