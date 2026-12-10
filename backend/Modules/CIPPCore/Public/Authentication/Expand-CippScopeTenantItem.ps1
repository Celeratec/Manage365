function Expand-CippScopeTenantItem {
    <#
    .SYNOPSIS
        Expand a role's tenant entries, resolving tenant groups to their member tenant ids.

    .DESCRIPTION
        Entries stored against a role are either literal tenant ids, the 'AllTenants' sentinel, or
        a tenant group reference that has to be resolved to the ids currently in that group.

        A group that cannot be expanded warns and contributes nothing, which is deliberate: the
        alternative - treating an unresolvable group as 'everything' - would widen access on the
        back of a lookup failure.

        Used by Get-CippAccessScopeRule for both the allowed and blocked lists.

    .PARAMETER Items
        The stored AllowedTenants or BlockedTenants entries.

    .PARAMETER Kind
        'allowed' or 'blocked', used only to make the warning readable.

    .EXAMPLE
        Expand-CippScopeTenantItem -Items $Permission.BlockedTenants -Kind 'blocked'

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Items,
        [string]$Kind
    )

    foreach ($Item in $Items) {
        if ($Item -is [PSCustomObject] -and $Item.type -eq 'Group') {
            try {
                # Strix Security MEDIUM: Use -BypassScopeFilter -FailOnUnresolvedGroup for blocked groups
                # to prevent authorization bypass when blocked groups are filtered out or unresolvable.
                # Blocked groups must fail closed: an unresolvable block should deny the entire scope,
                # not collapse to empty and allow everything else through.
                if ($Kind -eq 'blocked') {
                    $GroupMembers = Expand-CIPPTenantGroups -TenantFilter @($Item) -BypassScopeFilter -FailOnUnresolvedGroup
                } else {
                    # Allowed groups use default behavior (can expand to nothing if unresolvable)
                    $GroupMembers = Expand-CIPPTenantGroups -TenantFilter @($Item)
                }
                $GroupMembers | ForEach-Object { $_.addedFields.customerId }
            } catch {
                # For blocked groups, rethrow to prevent caching an empty block list
                if ($Kind -eq 'blocked') {
                    throw "Cannot expand blocked tenant group '$($Item.label)': $($_.Exception.Message)"
                }
                # For allowed groups, warn and continue (contributes nothing to allowed list)
                Write-Warning "Failed to expand $Kind tenant group '$($Item.label)': $($_.Exception.Message)"
            }
        } else {
            $Item
        }
    }
}
