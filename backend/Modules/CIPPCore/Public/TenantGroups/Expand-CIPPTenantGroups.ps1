function Expand-CIPPTenantGroups {
    <#
        .SYNOPSIS
            Expands a list of groups to their members.
        .DESCRIPTION
            This function takes a a tenant filter object and expands it to include all members of the groups.
        .EXAMPLE

    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory = $true)]
        $TenantFilter,
        [switch]$BypassScopeFilter,
        [switch]$FailOnUnresolvedGroup
    )
    $TenantList = Get-Tenants -IncludeErrors -BypassScopeFilter:$BypassScopeFilter
    $ExpandedGroups = $TenantFilter | ForEach-Object {
        $FilterValue = $_
        # Group lookup
        if ($_.type -eq 'Group') {
            $GroupResult = Get-TenantGroups -GroupId $_.value
            if (-not $GroupResult) {
                if (-not $FailOnUnresolvedGroup) {
                    # Expand to nothing: unresolvable reference is skipped unless caller needs fail-closed
                    Write-Warning "Tenant group '$($_.value)' (label: '$($_.label)') does not exist or could not be loaded; expanding to nothing."
                    return
                }
                # Authorization checks need fail-closed: throw on unresolvable group
                throw "Tenant group '$($_.value)' (label: '$($_.label)') does not exist or could not be loaded."
            }
            $members = $GroupResult.members
            $TenantList | Where-Object -Property customerId -In $members.customerId | ForEach-Object {
                $GroupMember = $_
                [PSCustomObject]@{
                    value       = $GroupMember.defaultDomainName
                    label       = $GroupMember.displayName
                    addedFields = $GroupMember | Select-Object defaultDomainName, displayName, customerId
                    type        = 'Tenant'
                }
            }
        } else {
            $FilterValue
        }
    }
    return $ExpandedGroups | Sort-Object -Property value -Unique
}
