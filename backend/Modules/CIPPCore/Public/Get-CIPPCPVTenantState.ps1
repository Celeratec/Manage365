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
        $ServicePrincipal = $null
        $ServicePrincipalExists = $false
    }

    $MissingAppRoles = [System.Collections.Generic.List[object]]::new()
    $DirectoryRoles = @()

    if ($ServicePrincipalExists) {
        $Defaults = Get-CippSamPermissions -NoDiff
        $CurrentRoles = @()
        try {
            $CurrentRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/appRoleAssignments" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)
        } catch {
            $CurrentRoles = @()
        }

        $ServicePrincipalList = [System.Collections.Generic.List[object]]::new()
        try {
            $SpList = New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals?`$select=AppId,id,displayName&`$top=999" -skipTokenCache $true -tenantid $CustomerId -NoAuthCheck $true
            foreach ($Sp in @($SpList)) { $ServicePrincipalList.Add($Sp) }
        } catch {
            # Missing resource SPs surface as missing roles below.
        }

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

        try {
            $DirectoryRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/memberOf/microsoft.graph.directoryRole?`$select=id,displayName,roleTemplateId" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)
        } catch {
            try {
                $DirectoryRoles = @(New-GraphGETRequest -uri "https://graph.microsoft.com/beta/servicePrincipals/$($ServicePrincipal.id)/memberOf/#microsoft.graph.directoryRole" -tenantid $CustomerId -skipTokenCache $true -NoAuthCheck $true)
            } catch {
                $DirectoryRoles = @()
            }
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
