locals {
  rg      = provider::azurerm::parse_resource_id(var.resource_group_id)
  rg_name = local.rg.resource_group_name

  # One instance per (identity, credential), keyed "identity|credential". Keys derive from input map
  # keys only, so they stay known at plan time.
  federated_credentials = {
    for item in flatten([
      for identity_name, identity in var.user_assigned_identities : [
        for cred_name, cred in identity.federated_credentials : {
          key           = "${identity_name}|${cred_name}"
          identity_name = identity_name
          cred_name     = cred_name
          issuer        = cred.issuer
          subject       = cred.subject
          audience      = cred.audience
          timeouts      = cred.timeouts
        }
      ]
    ]) : item.key => item
  }

  # (issuer, subject) pairs per identity, for the uniqueness check (Azure rejects duplicates).
  issuer_subject_pairs = [
    for k, c in local.federated_credentials : "${c.identity_name}|${c.issuer}|${c.subject}"
  ]

  # The identities that opt in to the assignment restrictions write.
  assignment_restrictions = {
    for k, v in var.user_assigned_identities : k => v.assignment_restrictions if v.assignment_restrictions != null
  }
}

resource "azurerm_user_assigned_identity" "this" {
  for_each = var.user_assigned_identities

  resource_group_name = local.rg_name
  location            = var.location
  tags                = merge(var.tags, coalesce(each.value.tags, {}))
  name                = each.key

  # azurerm takes only Regional. Left unset, it sends None: on create, and on the update that takes
  # Regional away. So None here is the argument left unset.
  isolation_scope = each.value.isolation_scope == "None" ? null : each.value.isolation_scope

  timeouts {
    create = each.value.timeouts.create
    read   = each.value.timeouts.read
    update = each.value.timeouts.update
    delete = each.value.timeouts.delete
  }
}

# An identity's assignment restrictions: the resource providers and resource types it can be
# assigned to. properties.assignmentRestrictions is in Microsoft.ManagedIdentity/userAssignedIdentities
# from api-version 2025-05-31-preview. azurerm 5.16.0 calls 2024-11-30 and has no argument for it, so
# an identity that sets assignment_restrictions gets it from this azapi write. Opt-in: with
# assignment_restrictions unset there is no instance and no azapi call.
#   - azapi_update_resource reads the identity, merges assignmentRestrictions into what it read and
#     PUTs the result, so the tags and isolationScope azurerm owns go back as Azure holds them. It
#     reads the identity on every plan, so a restriction changed outside Terraform shows as drift.
#   - A PATCH (azapi_resource_action) is not used: Azure removes every tag from an identity when a
#     PATCH body has no tags.
#   - azurerm's own updates (tags, isolation scope) keep the restriction, so nothing has to run
#     this write again after them.
#   - Taking assignment_restrictions away from an identity removes this resource from state and
#     sends nothing, so the restriction is not removed. { providers = [] } is what removes it.
resource "azapi_update_resource" "assignment_restrictions" {
  for_each = local.assignment_restrictions

  type        = "Microsoft.ManagedIdentity/userAssignedIdentities@${var.user_assigned_identity_api_version}"
  resource_id = azurerm_user_assigned_identity.this[each.key].id

  body = {
    properties = {
      assignmentRestrictions = { providers = each.value.providers }
    }
  }

  response_export_values = ["properties.assignmentRestrictions.providers"]

  # A write on the identity, so it takes the identity's timeouts.
  timeouts {
    create = var.user_assigned_identities[each.key].timeouts.update
    read   = var.user_assigned_identities[each.key].timeouts.read
    update = var.user_assigned_identities[each.key].timeouts.update
    delete = var.user_assigned_identities[each.key].timeouts.delete
  }
}

# Workload identity federation: an external OIDC token (matching issuer/subject/audience) is exchanged
# for this identity, so no client secret ever exists.
resource "azurerm_federated_identity_credential" "this" {
  for_each = local.federated_credentials

  # No resource_group_name or parent_id: azurerm 5 removed both, and the credential's group derives
  # from the identity id.
  name = each.value.cred_name

  user_assigned_identity_id = azurerm_user_assigned_identity.this[each.value.identity_name].id
  issuer                    = each.value.issuer
  subject                   = each.value.subject
  audience                  = each.value.audience

  timeouts {
    create = each.value.timeouts.create
    read   = each.value.timeouts.read
    update = each.value.timeouts.update
    delete = each.value.timeouts.delete
  }

  # One write to an identity at a time: the credentials wait for the assignment restrictions write.
  depends_on = [azapi_update_resource.assignment_restrictions]
}
