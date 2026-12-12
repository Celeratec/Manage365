function Get-CIPPJITAdminAllowedRoles {
    <#
    .SYNOPSIS
    Resolve which directory roles the calling user is permitted to assign via JIT Admin.

    .DESCRIPTION
    JIT Role Templates are named allow-lists of Entra directory roles that can be attached to a
    CIPP custom role (via the AllowedRolesTemplate property on the CustomRoles row). This function
    resolves the calling user's roles and returns the effective allow-list.

    Restrictive semantics, matching how CIPP combines multiple custom roles everywhere else
    ("assigning multiple custom roles is restrictive and not additive"):
      - Base roles (superadmin/admin/editor/readonly) do not carry templates. admin/superadmin are
        unaffected by custom roles and are always unrestricted.
      - A custom role with NO template contributes "all roles" (the universal set), so it never
        loosens the result - but on its own it does not restrict.
      - If the caller holds AT LEAST ONE templated custom role they are restricted, and the allow-list
        is the INTERSECTION of the templated roles' sets. An untemplated custom role therefore cannot
        be used to bypass a template held alongside it.
      - If NO custom role carries a template, the caller is unrestricted, so deployments with no
        templates assigned anywhere are undisturbed.

    Fails closed for restricted callers: a template (or role row) that cannot be read contributes an
    empty set to the intersection rather than opening access, so a lookup failure cannot escalate.

    .PARAMETER Headers
    The request headers (containing x-ms-client-principal) used to resolve the caller.

    .OUTPUTS
    PSCustomObject with:
      Resolved       [bool]     - $false when the caller could not be identified (callers must refuse).
      Restricted     [bool]     - $true when the allow-list should be enforced.
      AllowedRoleIds [string[]] - directory role template IDs the caller may assign (only meaningful when Restricted).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Headers
    )

    # CanAssignDirectoryRoles: write-path gates (Set-CIPPUserJITAdmin) require this so a
    # scheduler-only custom role without a JIT template cannot grant directory roles.
    $Unrestricted = [PSCustomObject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @(); CanAssignDirectoryRoles = $true }
    # Fail closed when the caller cannot be identified: Resolved=$false tells callers to refuse
    # rather than treating "unknown" as unrestricted.
    $Denied = [PSCustomObject]@{ Resolved = $false; Restricted = $true; AllowedRoleIds = @(); CanAssignDirectoryRoles = $false }

    # API clients authenticate via EasyAuth AAD app id (GUID principal-name), not a user principal blob.
    # Identify by GUID principal-name; idp is only a positive hint — scheduled tasks may drop idp.
    $ApiClientGuid = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    $PrincipalName = "$($Headers.'x-ms-client-principal-name')"
    $IdpHint = "$($Headers.'x-ms-client-principal-idp')"
    $IsApiClient = $PrincipalName -match $ApiClientGuid -and $IdpHint -in @('aad', '')
    if ($IsApiClient) {
        try {
            $Client = Get-CippApiClient -AppId $PrincipalName
        } catch {
            Write-Warning "JIT allowed-roles: failed to load API client '$PrincipalName': $($_.Exception.Message)"
            return $Denied
        }
        if (-not $Client) {
            return $Denied
        }
        $ClientRoles = @($Client.Role | Where-Object { $_ })
        if ($ClientRoles.Count -eq 0) {
            $ClientRoles = @('cipp-api')
        }
        $CallingUser = [PSCustomObject]@{ userRoles = $ClientRoles }
    } else {
        # Resolve the calling user's roles, including Entra group-based roles (mirrors Test-CIPPAccess)
        try {
            $CallingUser = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json
        } catch {
            return $Denied
        }

        # EasyAuth sends claims, not userDetails/userRoles. Rebuild the identity the same way
        # Test-CIPPAccess does, otherwise a claims-shaped caller resolves to no role at all.
        if ($CallingUser.claims -and [string]::IsNullOrWhiteSpace($CallingUser.userDetails)) {
            $Claims = @($CallingUser.claims)
            $Upn = ($Claims | Where-Object { $_.typ -in @('preferred_username', 'upn', 'http://schemas.xmlsoap.org/ws/2005/05/identity/claims/upn', 'email', 'http://schemas.xmlsoap.org/ws/2005/05/identity/claims/emailaddress') } | Select-Object -First 1).val
            if ([string]::IsNullOrWhiteSpace($Upn)) { $Upn = $Headers.'x-ms-client-principal-name' }
            $Oid = ($Claims | Where-Object { $_.typ -in @('http://schemas.microsoft.com/identity/claims/objectidentifier', 'oid') } | Select-Object -First 1).val
            $CallingUser = [PSCustomObject]@{
                identityProvider = 'aad'
                userId           = $Oid
                userDetails      = $Upn
                userRoles        = @('authenticated', 'anonymous')
            }
        }

        # Never trust userRoles from the Headers blob — a scheduled task can forge admin/editor.
        # Always re-resolve from directory/cache via userDetails/userId.
        if ([string]::IsNullOrWhiteSpace($CallingUser.userDetails) -and [string]::IsNullOrWhiteSpace($CallingUser.userId)) {
            return $Denied
        }
        $CallingUser = Test-CIPPAccessUserRole -User ([PSCustomObject]@{
                identityProvider = 'aad'
                userId           = $CallingUser.userId
                userDetails      = $CallingUser.userDetails
                userRoles        = @('authenticated', 'anonymous')
            })
        if (-not $CallingUser.userRoles) { return $Denied }
        # Test-CIPPAccessUserRole returns the EasyAuth placeholder pair when group lookup fails.
        # That pair is truthy but not a real role set — treat it as unresolved.
        if (($CallingUser.userRoles | Measure-Object).Count -eq 2 -and $CallingUser.userRoles -contains 'authenticated' -and $CallingUser.userRoles -contains 'anonymous') {
            return $Denied
        }
    }

    # Whether this caller holds Identity.Role.ReadWrite (or admin). Write-path gates need this
    # so a scheduler-only role without a JIT template cannot grant directory roles.
    $CanAssignDirectoryRoles = $false
    if ($CallingUser.userRoles -contains 'admin' -or $CallingUser.userRoles -contains 'superadmin') {
        $CanAssignDirectoryRoles = $true
    } else {
        foreach ($RoleName in @($CallingUser.userRoles)) {
            if ($RoleName -in @('anonymous', 'authenticated')) { continue }
            if ($RoleName -in @('editor', 'readonly')) {
                # Base roles live in cipp-roles.json, not the CustomRoles table.
                try {
                    $BaseRole = ([System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config' 'cipp-roles.json')) | ConvertFrom-Json).$RoleName
                    $Included = @($BaseRole.include).Where({ 'Identity.Role.ReadWrite' -like $_ }).Count -gt 0
                    $Excluded = @($BaseRole.exclude).Where({ 'Identity.Role.ReadWrite' -like $_ }).Count -gt 0
                    if ($Included -and -not $Excluded) {
                        $CanAssignDirectoryRoles = $true
                        break
                    }
                } catch {
                    Write-Warning "JIT allowed-roles: failed to read base role '$RoleName': $($_.Exception.Message)"
                }
                continue
            }
            try {
                $RolePerms = Get-CIPPRolePermissions -RoleName $RoleName
                if (@($RolePerms.Permissions) -contains 'Identity.Role.ReadWrite') {
                    $CanAssignDirectoryRoles = $true
                    break
                }
            } catch {
                Write-Warning "JIT allowed-roles: failed to read permissions for '$RoleName': $($_.Exception.Message)"
            }
        }
    }

    # admin/superadmin people are unaffected by custom roles (CIPP convention) -> never restricted.
    # Do not apply that exemption to API clients.
    if (-not $IsApiClient -and ($CallingUser.userRoles -contains 'admin' -or $CallingUser.userRoles -contains 'superadmin')) {
        return $Unrestricted
    }

    $DefaultRoles = @('superadmin', 'admin', 'editor', 'readonly', 'anonymous', 'authenticated')
    $CustomRoleNames = @($CallingUser.userRoles | Where-Object { $DefaultRoles -notcontains $_ })

    # No custom role -> unrestricted for interactive users (base roles have no template).
    # API clients with only a base role (e.g. editor) must not become unrestricted — that would
    # let a capped operator mint an editor client and grant Global Administrator.
    if ($CustomRoleNames.Count -eq 0) {
        if ($IsApiClient) {
            return [PSCustomObject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @(); CanAssignDirectoryRoles = $false }
        }
        return [PSCustomObject]@{
            Resolved                 = $true
            Restricted               = $false
            AllowedRoleIds           = @()
            CanAssignDirectoryRoles  = $CanAssignDirectoryRoles
        }
    }

    $Table = Get-CIPPTable -tablename 'CustomRoles'
    $TemplateTable = Get-CIPPTable -tablename 'templates'

    # Each templated custom role contributes one set of allowed role IDs. Untemplated custom roles
    # contribute nothing (they represent the universal set and never tighten the intersection).
    $TemplatedSets = [System.Collections.Generic.List[object]]::new()

    foreach ($RoleName in $CustomRoleNames) {
        try {
            $SafeRole = ConvertTo-CIPPODataFilterValue -Value ($RoleName.ToLower()) -Type String
            $RoleRow = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'CustomRoles' and RowKey eq '$SafeRole'"
        } catch {
            Write-Warning "JIT allowed-roles: failed to read custom role '$RoleName': $($_.Exception.Message)"
            # Cannot confirm whether this role is templated -> fail closed: contribute an empty set.
            $TemplatedSets.Add([string[]]@())
            continue
        }

        # A role with no template assigned represents the universal set - skip it (it never restricts).
        if (-not $RoleRow -or [string]::IsNullOrWhiteSpace($RoleRow.AllowedRolesTemplate)) {
            continue
        }

        try {
            $TemplateRef = $RoleRow.AllowedRolesTemplate | ConvertFrom-Json -ErrorAction Stop
        } catch {
            $TemplateRef = $RoleRow.AllowedRolesTemplate
        }
        $TemplateGuid = if ($TemplateRef -is [string]) { $TemplateRef } else { $TemplateRef.value ?? $TemplateRef.GUID }

        # A blank template reference is equivalent to no template -> universal set, skip it.
        if ([string]::IsNullOrWhiteSpace($TemplateGuid)) {
            continue
        }

        try {
            $SafeGuid = ConvertTo-CIPPODataFilterValue -Value $TemplateGuid -Type Guid
            $TemplateRow = Get-CIPPAzDataTableEntity @TemplateTable -Filter "PartitionKey eq 'JITRoleTemplate' and RowKey eq '$SafeGuid'"
        } catch {
            Write-Warning "JIT allowed-roles: failed to read JIT Role Template '$TemplateGuid': $($_.Exception.Message)"
            $TemplateRow = $null
        }

        # A templated role whose template cannot be resolved contributes an empty set (fail closed).
        if (-not $TemplateRow) {
            $TemplatedSets.Add([string[]]@())
            continue
        }

        try {
            $TemplateData = $TemplateRow.JSON | ConvertFrom-Json -Depth 10 -ErrorAction Stop
        } catch {
            $TemplatedSets.Add([string[]]@())
            continue
        }
        $Ids = foreach ($Role in @($TemplateData.roles)) {
            $Id = if ($Role -is [string]) { $Role } else { $Role.value ?? $Role.ObjectId }
            if (-not [string]::IsNullOrWhiteSpace($Id)) { [string]$Id }
        }
        $TemplatedSets.Add([string[]]@($Ids))
    }

    # No templated custom role -> nothing restricts interactive users (untemplated custom roles
    # are the universal set). API clients cannot escape a template by registering under an
    # untemplated role the operator already holds — fail closed instead.
    if ($TemplatedSets.Count -eq 0) {
        if ($IsApiClient) {
            return [PSCustomObject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @(); CanAssignDirectoryRoles = $false }
        }
        return [PSCustomObject]@{
            Resolved                = $true
            Restricted              = $false
            AllowedRoleIds          = @()
            CanAssignDirectoryRoles = $CanAssignDirectoryRoles
        }
    }

    # Restricted: the allow-list is the intersection of every templated role's set (most restrictive wins).
    $Intersection = $null
    foreach ($Set in $TemplatedSets) {
        if ($null -eq $Intersection) {
            $Intersection = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Set))
        } else {
            $Intersection.IntersectWith([string[]]@($Set))
        }
    }

    return [PSCustomObject]@{
        Resolved                = $true
        Restricted              = $true
        AllowedRoleIds          = @($Intersection)
        CanAssignDirectoryRoles = $CanAssignDirectoryRoles
    }
}
