function Test-CippRequestScopedPermission {
    <#
    .SYNOPSIS
        Test whether the current request's caller has a specific permission scoped to a target tenant.

    .DESCRIPTION
        Checks whether the authenticated user has the specified permission for the target tenant,
        using the same role-to-tenant scoping logic as Test-CIPPAccess. This function must be
        called after Test-CIPPAccess has set the access context.

        Returns a hashtable with:
        - Allowed (bool): whether the permission is granted for the target tenant
        - Reason (string): explanation if denied, null if allowed

        Note: The admin/superadmin exemption from custom role tenant scoping is based on the
        user's base role. Users with an admin or superadmin base role can access any tenant,
        even if their custom roles would block specific tenants

    .PARAMETER RequiredPermission
        The permission to check (e.g., 'Exchange.SpamFilter.ReadWrite')

    .PARAMETER TenantFilter
        The target tenant ID or 'AllTenants'

    .PARAMETER PermissionName
        Display name for the permission in error messages

    .PARAMETER EndpointName
        Current endpoint name (e.g., 'ExecExoAllowlistedCmdlet'). When provided, denies
        if any custom role blocks this endpoint - a blocked endpoint cannot supply permissions.

    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RequiredPermission,

        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,

        [Parameter(Mandatory = $true)]
        [string]$PermissionName,

        [Parameter()]
        [string]$EndpointName
    )

    # Access context is set by Test-CIPPAccess in this module's script scope
    $AccessContext = $script:CippAccessUserContext
    if (-not $AccessContext -or -not $AccessContext.Roles) {
        return @{
            Allowed = $false
            Reason  = "Access context not available. $PermissionName requires $RequiredPermission."
        }
    }

    $UserRoles = @($AccessContext.Roles)
    if ($UserRoles.Count -eq 0) {
        return @{
            Allowed = $false
            Reason  = "No roles found. $RequiredPermission permission is required."
        }
    }

    # Load base roles configuration
    if (-not $script:CIPPBaseRoles) {
        try {
            if ($env:CIPPRootPath) {
                $BaseRolesPath = Join-Path $env:CIPPRootPath 'Config' | Join-Path -ChildPath 'cipp-roles.json'
                if (Test-Path $BaseRolesPath) {
                    $script:CIPPBaseRoles = [System.IO.File]::ReadAllText($BaseRolesPath) | ConvertFrom-Json
                }
            }
        } catch {
            # If config can't be loaded, fail closed
            return @{
                Allowed = $false
                Reason  = "Failed to load role configuration. $RequiredPermission permission is required."
            }
        }
    }

    $DefaultRoles = @('superadmin', 'admin', 'editor', 'readonly', 'anonymous', 'authenticated')

    # Check for anonymous or authenticated roles (which have no write permissions)
    if ($UserRoles -contains 'anonymous' -or $UserRoles -contains 'authenticated') {
        return @{
            Allowed = $false
            Reason  = "$PermissionName requires proper authentication and $RequiredPermission permission."
        }
    }

    # Determine base role and check permission
    $BaseRole = $null
    if ($script:CIPPBaseRoles) {
        foreach ($RoleName in @('superadmin', 'admin', 'editor', 'readonly')) {
            if ($UserRoles -contains $RoleName) {
                $BaseRole = $script:CIPPBaseRoles.PSObject.Properties | Where-Object { $_.Name -eq $RoleName } | Select-Object -First 1
                break
            }
        }
    } else {
        # If no config loaded, fail closed
        return @{
            Allowed = $false
            Reason  = "Role configuration unavailable. $RequiredPermission permission is required."
        }
    }

    # Check base role permission with exact matching and wildcard support (case-insensitive)
    if ($null -ne $BaseRole) {
        $BaseRoleAllowed = $false
        foreach ($Include in $BaseRole.Value.include) {
            # Support exact match or wildcard patterns (*, *.Read, Exchange.*)
            if ($RequiredPermission -eq $Include) {
                $BaseRoleAllowed = $true
                break
            }
            # Wildcard matching: split on *, escape parts, rejoin with .*
            if ($Include.Contains('*')) {
                $Parts = $Include -split '\*'
                $EscapedParts = $Parts | ForEach-Object { [regex]::Escape($_) }
                $Pattern = '^' + ($EscapedParts -join '.*') + '$'
                if ($RequiredPermission -match $Pattern) {
                    $BaseRoleAllowed = $true
                    break
                }
            }
        }
        foreach ($Exclude in $BaseRole.Value.exclude) {
            if ($RequiredPermission -eq $Exclude) {
                $BaseRoleAllowed = $false
                break
            }
            # Wildcard matching for exclude patterns
            if ($Exclude.Contains('*')) {
                $Parts = $Exclude -split '\*'
                $EscapedParts = $Parts | ForEach-Object { [regex]::Escape($_) }
                $Pattern = '^' + ($EscapedParts -join '.*') + '$'
                if ($RequiredPermission -match $Pattern) {
                    $BaseRoleAllowed = $false
                    break
                }
            }
        }
        if (-not $BaseRoleAllowed) {
            return @{
                Allowed = $false
                Reason  = "$PermissionName requires $RequiredPermission permission."
            }
        }

        # admin/superadmin are not restricted by custom roles, so the base role decides.
        if ($BaseRole.Name -in @('superadmin', 'admin')) {
            return @{ Allowed = $true; Reason = $null }
        }

        # editor/readonly are restricted by their custom roles: fall through so the
        # permission must also be granted there, unless the caller holds no custom role.
        $CustomRoles = $UserRoles | Where-Object { $DefaultRoles -notcontains $_ }
        if ($CustomRoles.Count -eq 0) {
            return @{ Allowed = $true; Reason = $null }
        }
    }

    # Check custom roles with tenant scoping (reusing Test-CIPPAccess logic)
    $CustomRoles = $UserRoles | Where-Object { $DefaultRoles -notcontains $_ }
    if ($CustomRoles.Count -gt 0) {
        # Build permission set from custom roles
        $PermissionSet = foreach ($CustomRole in $CustomRoles) {
            try {
                Get-CIPPRolePermissions -RoleName $CustomRole
            } catch {
                Write-Warning "Failed to get permissions for role '$CustomRole': $($_.Exception.Message)"
            }
        }

        # If no custom role permissions loaded, fail closed
        if (-not $PermissionSet -or $PermissionSet.Count -eq 0) {
            return @{
                Allowed = $false
                Reason  = "Custom role permissions unavailable. $RequiredPermission permission is required."
            }
        }

        # Find roles that grant the required permission (exact match, case-insensitive)
        $GrantingRoles = @(foreach ($Role in $PermissionSet) {
            $HasPermission = $false
            foreach ($Perm in $Role.Permissions) {
                if ($Perm -eq $RequiredPermission) {
                    $HasPermission = $true
                    break
                }
            }
            if ($HasPermission) { $Role }
        })

        # L1 security fix: A role that blocks this endpoint cannot supply permissions for it
        if ($EndpointName) {
            $BlockingRoles = @($GrantingRoles | Where-Object { $_.BlockedEndpoints -contains $EndpointName })
            if ($BlockingRoles.Count -gt 0) {
                $BlockingRoleName = $BlockingRoles[0].Role
                return @{
                    Allowed = $false
                    Reason  = "$PermissionName requires $RequiredPermission, but your role '$BlockingRoleName' blocks this endpoint."
                }
            }
        }

        if ($GrantingRoles.Count -eq 0) {
            return @{
                Allowed = $false
                Reason  = "$PermissionName requires $RequiredPermission permission."
            }
        }

        # Deny scoped roles with tenant restrictions that cannot be safely evaluated:
        # - ANY blocked tenants (literal or group) - cannot evaluate without proper group expansion
        # - ANY tenant groups in AllowedTenants - cannot expand groups without infrastructure
        # Roles with simple AllowedTenants lists (literal tenant IDs only) can proceed to 
        # normal Test-CippRoleTenantScope evaluation.
        foreach ($Role in $GrantingRoles) {
            # Check for blocked tenants (any entry, literal or group, is a problem)
            $HasBlockedTenants = $Role.BlockedTenants -and $Role.BlockedTenants.Count -gt 0
            
            # Check for tenant groups in AllowedTenants
            # Support both PSCustomObject (from role config) and hashtable (from JSON deserialization)
            # Case-insensitive check for type='Group' or type='group'
            $HasGroupInAllowedTenants = $false
            if ($Role.AllowedTenants -and $Role.AllowedTenants.Count -gt 0) {
                foreach ($Item in $Role.AllowedTenants) {
                    # PSCustomObject shape (case-insensitive, trim whitespace, fail closed on non-string/array)
                    if ($Item -is [PSCustomObject] -and $Item.type) {
                        # Fail closed: array, non-string, or any element='Group' → restricted (B1: array cast joins with space)
                        if ($Item.type -is [array]) {
                            # Array type: check if any element -ieq 'Group' → deny
                            foreach ($Element in $Item.type) {
                                if ([string]$Element -ieq 'Group') {
                                    $HasGroupInAllowedTenants = $true
                                    break
                                }
                            }
                            if ($HasGroupInAllowedTenants) { break }
                        }
                        elseif ($Item.type -isnot [string]) {
                            # Non-string, non-array (e.g., $true, number) → deny
                            $HasGroupInAllowedTenants = $true
                            break
                        }
                        else {
                            # Single string: trim and check
                            $TypeValue = [string]$Item.type
                            if ($TypeValue.Trim() -ieq 'Group') {
                                $HasGroupInAllowedTenants = $true
                                break
                            }
                        }
                    }
                    # Hashtable shape (from JSON deserialization, case-insensitive, trim whitespace, fail closed on non-string/array)
                    if ($Item -is [hashtable] -and $Item['type']) {
                        # Fail closed: array, non-string, or any element='Group' → restricted (B1: array cast joins with space)
                        if ($Item['type'] -is [array]) {
                            # Array type: check if any element -ieq 'Group' → deny
                            foreach ($Element in $Item['type']) {
                                if ([string]$Element -ieq 'Group') {
                                    $HasGroupInAllowedTenants = $true
                                    break
                                }
                            }
                            if ($HasGroupInAllowedTenants) { break }
                        }
                        elseif ($Item['type'] -isnot [string]) {
                            # Non-string, non-array (e.g., $true, number) → deny
                            $HasGroupInAllowedTenants = $true
                            break
                        }
                        else {
                            # Single string: trim and check
                            $TypeValue = [string]$Item['type']
                            if ($TypeValue.Trim() -ieq 'Group') {
                                $HasGroupInAllowedTenants = $true
                                break
                            }
                        }
                    }
                }
            }
            
            if ($HasBlockedTenants -or $HasGroupInAllowedTenants) {
                return @{
                    Allowed = $false
                    Reason  = "$PermissionName is not available for roles with blocked tenants or tenant groups until group authorization is implemented. Role '$($Role.Role)' has tenant restrictions."
                }
            }
        }

        # Load tenants list for scope resolution
        $Tenants = @(try { Get-Tenants -IncludeErrors } catch { @() })

        # Check if any granting role covers the target tenant
        # M1: Test-CippRoleTenantScope throws on blocked-group expansion failure (fail closed)
        $TenantCovered = $false
        try {
            foreach ($Role in $GrantingRoles) {
                if (Test-CippRoleTenantScope -Role $Role -TenantFilter $TenantFilter -Tenants $Tenants -ApiRole $RequiredPermission) {
                    $TenantCovered = $true
                    break
                }
            }
        } catch {
            # Tenant scope check failed (e.g., blocked group cannot be resolved) - fail closed
            return @{
                Allowed = $false
                Reason  = "Authorization check failed: $($_.Exception.Message)"
            }
        }

        if (-not $TenantCovered) {
            # Determine tenant name for error message
            $TenantName = if ($TenantFilter -eq 'AllTenants') {
                'all tenants'
            } else {
                $Tenant = $Tenants | Where-Object { $_.customerId -eq $TenantFilter -or $_.defaultDomainName -eq $TenantFilter } | Select-Object -First 1
                if ($Tenant) { $Tenant.defaultDomainName } else { $TenantFilter }
            }
            return @{
                Allowed = $false
                Reason  = "$PermissionName requires $RequiredPermission permission for $TenantName."
            }
        }

        return @{ Allowed = $true; Reason = $null }
    }

    # If we got here with a base role but no custom roles, check failed (shouldn't happen)
    return @{
        Allowed = $false
        Reason  = "$PermissionName requires $RequiredPermission permission."
    }
}
