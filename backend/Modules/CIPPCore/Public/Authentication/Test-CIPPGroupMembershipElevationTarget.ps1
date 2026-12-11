function Test-CIPPGroupMembershipElevationTarget {
    <#
    .SYNOPSIS
    Whether adding a member/owner to this group is a privilege-elevation write.

    .DESCRIPTION
    Returns $true when membership grants an Entra directory role (isAssignableToRole) or maps to a
    CIPP AccessRoleGroups role (partner-tenant group that becomes a CIPP role). Callers use this to
    decide whether the JIT Role Template / approval gate must run.

    .PARAMETER GroupId
    Directory object id of the target group.

    .PARAMETER TenantFilter
    Tenant where the group lives (used for the Graph isAssignableToRole read).

    .OUTPUTS
    [bool]
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$GroupId,

        [Parameter(Mandatory = $true)]
        [string]$TenantFilter
    )

    if ("$GroupId" -match '[/?#\\]|(\.\.)') {
        return $true
    }
    $Parsed = [guid]::Empty
    if ([guid]::TryParse($GroupId, [ref]$Parsed)) {
        $GroupId = $Parsed.ToString('D')
    }

    # A tenant id or domain never carries these; a stringified {value,label} selector does, and
    # New-GraphGetRequest refuses it with a non-terminating error that would read as "not privileged".
    if ([string]::IsNullOrWhiteSpace($TenantFilter) -or $TenantFilter -match '[@{}\s/\\?#;=]') {
        return $true
    }

    $RoleAssignable = $false
    try {
        $GroupMeta = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/groups/$GroupId`?`$select=id,isAssignableToRole" -tenantid $TenantFilter -ErrorAction Stop
        if (-not $GroupMeta) { return $true }
        $RoleAssignable = [bool]$GroupMeta.isAssignableToRole
    } catch {
        # Fail closed when the flag cannot be read.
        $RoleAssignable = $true
    }
    if ($RoleAssignable) { return $true }

    try {
        $AccessGroupsTable = Get-CippTable -TableName AccessRoleGroups
        $AccessGroups = @(Get-CIPPAzDataTableEntity @AccessGroupsTable -Filter "PartitionKey eq 'AccessRoleGroups'")
        if (@($AccessGroups | Where-Object { $_.GroupId -eq $GroupId }).Count -gt 0) {
            return $true
        }
    } catch {
        Write-Warning "Test-CIPPGroupMembershipElevationTarget: AccessRoleGroups read failed for '$GroupId': $($_.Exception.Message)"
        $AccessGroups = @()
    }

    # Members of a group nested at any depth inside an AccessRoleGroups group inherit its CIPP role
    # (role resolution uses transitiveMemberOf), so check every ancestor, not just direct parents.
    $AccessGroupIds = @($AccessGroups | ForEach-Object { [string]$_.GroupId } | Where-Object { $_ })
    if ($AccessGroupIds.Count -gt 0) {
        try {
            $ParentGroups = @(New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMemberOf/microsoft.graph.group?`$select=id" -tenantid $TenantFilter -ErrorAction Stop)
            if (@($ParentGroups | Where-Object { $AccessGroupIds -contains [string]$_.id }).Count -gt 0) {
                return $true
            }
        } catch {
            # Fail closed when parent groups cannot be read.
            return $true
        }
    }

    return $false
}
