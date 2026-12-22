function Get-CIPPBaselineAssignmentTargets {
    <#
    .SYNOPSIS
        Returns the tenants and tenant groups a saved baseline currently runs against.
    .DESCRIPTION
        Read from the baseline's delta rows - the assignment the baseline actually executes - in the
        shape Assert-CippTenantAccess takes: 'AllTenants', a tenant id, or a { type = 'Group' } selector.
        The 'Exported Template' import placeholder is never runnable, so it is not returned. Endpoints
        that rewrite an existing baseline authorize these so a tenant-scoped caller cannot change what
        runs on tenants outside their scope.
    .PARAMETER GUID
        The baseline id.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$GUID
    )

    $SafeGuid = ConvertTo-CIPPODataFilterValue -Value $GUID
    $DeltaTable = Get-CippTable -tablename 'Baselines'
    $Deltas = @(Get-CIPPAzDataTableEntity @DeltaTable -Filter "PartitionKey eq 'standardItem' and templateId eq '$SafeGuid'")

    $Seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Delta in $Deltas) {
        $ScopeId = "$($Delta.scopeId)"
        if (-not $ScopeId -or $ScopeId -eq 'Exported Template') { continue }
        if (-not $Seen.Add("$($Delta.scope)|$ScopeId")) { continue }
        switch ("$($Delta.scope)") {
            'allTenants' { 'AllTenants' }
            'group' { [PSCustomObject]@{ type = 'Group'; value = $ScopeId; label = "$($Delta.scopeName ?? $ScopeId)" } }
            default { $ScopeId }
        }
    }
}
