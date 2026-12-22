function Invoke-RemoveBaseline {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.Baselines.ReadWrite
    .DESCRIPTION
        Deletes a baseline with its rollout state, delta rows, and resolved rows - the
        alignment view reflects the removal immediately.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $ID = $Request.Body.ID ?? $Request.Query.ID
    try {
        if (-not $ID) { throw 'Provide the ID of the baseline to remove.' }
        $SafeID = ConvertTo-CIPPODataFilterValue -Value $ID

        $Table = Get-CippTable -tablename 'BaselineRollouts'
        $Entity = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'rollout' and RowKey eq '$SafeID'"
        if (-not $Entity) { throw "No baseline found with ID $ID." }
        $BaselineName = $Entity.templateName ?? $ID

        # Deleting a baseline removes its rollout for every tenant it is assigned to. Scoped callers may
        # only delete baselines whose assigned tenants are all in their list; an unassigned or AllTenants
        # baseline needs an unrestricted (AllTenants) scope. Checked before anything is removed.
        $AllowedTenants = Test-CIPPAccess -Request $Request -TenantList
        if ($AllowedTenants -notcontains 'AllTenants') {
            $Assigned = @()
            if ($Entity.assignedTo) {
                $Assigned = @(ConvertFrom-Json -InputObject $Entity.assignedTo -ErrorAction Stop)
            }
            $Denied = [System.Collections.Generic.List[string]]::new()
            if ($Assigned.Count -eq 0) { $Denied.Add('unassigned (all tenants)') }
            foreach ($Item in $Assigned) {
                if ($Item.value -eq 'AllTenants') {
                    $Denied.Add('All Tenants')
                    continue
                }
                if ($Item.type -eq 'Group') {
                    foreach ($TargetId in @(Expand-CIPPTenantGroups -TenantFilter @($Item)).addedFields.customerId) {
                        if ($AllowedTenants -notcontains $TargetId) { $Denied.Add($Item.label ?? $Item.value) }
                    }
                    continue
                }
                $TargetId = $Item.addedFields.customerId ?? (Get-Tenants -TenantFilter $Item.value).customerId
                if ($AllowedTenants -notcontains $TargetId) { $Denied.Add($Item.label ?? $Item.value) }
            }
            if ($Denied.Count -gt 0) {
                $DeniedText = $Denied -join ', '
                Write-LogMessage -headers $Request.Headers -API $APIName -message "Blocked baseline removal $BaselineName ($ID); caller is not permitted for: $DeniedText" -Sev 'Warning'
                return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::Forbidden
                        Body       = [pscustomobject]@{ Results = "Access to this baseline's tenants is not allowed: $DeniedText" }
                    })
            }
        }

        Remove-CIPPAzDataTableEntity -Force @Table -Entity $Entity

        # The exploded delta rows and rollout state for this baseline go with it.
        $DeltaTable = Get-CippTable -tablename 'Baselines'
        $DeltaRows = Get-CIPPAzDataTableEntity @DeltaTable -Filter "PartitionKey eq 'standardItem' and templateId eq '$SafeID'"
        if ($DeltaRows) {
            Remove-CIPPAzDataTableEntity -Force @DeltaTable -Entity $DeltaRows
        }
        $StateTable = Get-CippTable -tablename 'BaselineRolloutState'
        $StateRows = Get-CIPPAzDataTableEntity @StateTable -Filter "PartitionKey eq '$SafeID'"
        if ($StateRows) {
            Remove-CIPPAzDataTableEntity -Force @StateTable -Entity $StateRows
        }
        $ResolvedTable = Get-CippTable -tablename 'BaselineAlignment'
        $ResolvedRows = Get-CIPPAzDataTableEntity @ResolvedTable -Filter "TemplateId eq '$SafeID'"
        if ($ResolvedRows) {
            Remove-CIPPAzDataTableEntity -Force @ResolvedTable -Entity $ResolvedRows
        }

        Write-LogMessage -headers $Request.Headers -API $APIName -message "Removed baseline $BaselineName ($ID)." -Sev 'Info'
        $Results = [pscustomobject]@{ Results = "Successfully removed baseline $BaselineName" }
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        Write-LogMessage -headers $Request.Headers -API $APIName -message "Failed to remove baseline: $($_.Exception.Message)" -Sev 'Error'
        $Results = [pscustomobject]@{ Results = "Failed to remove baseline: $($_.Exception.Message)" }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Results
        })
}
