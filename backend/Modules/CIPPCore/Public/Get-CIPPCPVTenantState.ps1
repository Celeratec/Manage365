function Get-CIPPCPVTenantState {
    <#
    .SYNOPSIS
        Snapshot CPV / CIPP-SAM state for one customer tenant.
    .DESCRIPTION
        Returns the cpvtenants row for the current ApplicationID, whether the CIPP-SAM service
        principal exists, missing application roles versus Get-CippSamPermissions -NoDiff defaults,
        and the SAM principal's directory-role membership.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$CustomerId
    )

    $Table = Get-CIPPTable -TableName cpvtenants
    $CpvRows = @(Get-CIPPAzDataTableEntity @Table | Where-Object -Property Tenant -EQ $CustomerId)
    $ConsentRow = $CpvRows | Where-Object { $_.applicationId -eq $env:ApplicationID } | Select-Object -First 1

    $ServicePrincipal = $null
    $ServicePrincipalExists = $false
    try {
        $ServicePrincipal = New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals(appId='$($env:ApplicationID)')?`$select=id,appId,displayName" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true
        if ($ServicePrincipal -and $ServicePrincipal.id) {
            $ServicePrincipalExists = $true
        }
    } catch {
        # Only a genuine not-found means the principal is missing. Throttling, token and other
        # Graph errors must surface so a transient failure is never reported as "missing".
        if ("$($_.Exception.Message)" -notmatch '404|NotFound|Request_ResourceNotFound|does not exist') { throw }
        $ServicePrincipal = $null
        $ServicePrincipalExists = $false
    }

    $MissingAppRoles = [System.Collections.Generic.List[object]]::new()
    $DirectoryRoles = @()

    if ($ServicePrincipalExists) {
        $Defaults = Get-CippSamPermissions -NoDiff
        # A failed lookup must fail the snapshot. Treating it as empty would report every
        # permission as missing, or every resource principal as absent, after a transient error.
        $CurrentRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/appRoleAssignments" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)

        $ServicePrincipalList = [System.Collections.Generic.List[object]]::new()
        $SpList = New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals?`$select=AppId,id,displayName&`$top=999" -skipTokenCache $true -tenantid $CustomerId -NoAuthCheck $true
        foreach ($Sp in @($SpList)) { $ServicePrincipalList.Add($Sp) }

        if ($Defaults.Permissions) {
            foreach ($AppId in @($Defaults.Permissions.PSObject.Properties.Name)) {
                $ResourceSp = $ServicePrincipalList | Where-Object -Property AppId -EQ $AppId | Select-Object -First 1
                foreach ($Permission in @($Defaults.Permissions.$AppId.applicationPermissions)) {
                    if (-not $Permission.id) { continue }
                    $AlreadyGranted = $false
                    if ($ResourceSp) {
                        $AlreadyGranted = [bool]($CurrentRoles | Where-Object {
                                $_.appRoleId -eq $Permission.id -and $_.resourceId -eq $ResourceSp.id
                            } | Select-Object -First 1)
                    }
                    if (-not $AlreadyGranted) {
                        $MissingAppRoles.Add([pscustomobject]@{
                                ResourceAppId   = $AppId
                                AppRoleId       = $Permission.id
                                PermissionValue = $Permission.value
                                ResourceSpFound = [bool]$ResourceSp
                            })
                    }
                }
            }
        }

        # Directory roles are reported as an answer only when a query succeeds. If both fail, the
        # error propagates instead of reporting an empty role list.
        try {
            $DirectoryRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/memberOf/microsoft.graph.directoryRole?`$select=id,displayName,roleTemplateId" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)
        } catch {
            $DirectoryRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/memberOf/#microsoft.graph.directoryRole" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)
        }
    }

    return [pscustomobject]@{
        CpvTenantRow             = $ConsentRow
        ServicePrincipalExists   = $ServicePrincipalExists
        ServicePrincipal         = $ServicePrincipal
        MissingAppRoles          = @($MissingAppRoles)
        DirectoryRoles           = @($DirectoryRoles)
    }
}
