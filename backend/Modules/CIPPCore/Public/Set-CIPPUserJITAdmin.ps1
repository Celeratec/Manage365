function Set-CIPPUserJITAdmin {
    <#
    .SYNOPSIS
    Just-in-time admin management

    .DESCRIPTION
    Just-in-time admin management for CIPP. This function can create users, add roles, remove roles, delete, or disable a user.

    .PARAMETER TenantFilter
    Tenant to manage for JIT admin

    .PARAMETER User
    User object to manage JIT admin roles, required property UserPrincipalName - If user is being created we also require FirstName and LastName. Optional UsageLocation (ISO 3166-1 alpha-2 country code) can be provided for user creation.

    .PARAMETER Roles
    List of Role GUIDs to add or remove

    .PARAMETER Groups
    List of Group GUIDs to add or remove

    .PARAMETER Action
    Action to perform: Create, AddRoles, RemoveRoles, DeleteUser, DisableUser

    .PARAMETER Expiration
    DateTime for expiration

    .PARAMETER Reason
    Reason for JIT admin assignment. Defaults to 'No reason provided' as due to backwards compatibility this is not a mandatory field.

    .PARAMETER Headers
    Headers to include in logging

    .EXAMPLE
    Set-CIPPUserJITAdmin -TenantFilter 'contoso.onmicrosoft.com' -Headers@{UserPrincipalName = 'jit@contoso.onmicrosoft.com'} -Roles @('62e90394-69f5-4237-9190-012177145e10') -Action 'AddRoles' -Expiration (Get-Date).AddDays(1) -Reason 'Emergency access'

    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TenantFilter,
        [Parameter(Mandatory = $true)]
        [hashtable]$User,
        [string[]]$Roles,
        [string[]]$Groups,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Create', 'AddRoles', 'AddGroups', 'AddRolesAndGroups', 'RemoveRoles', 'RemoveGroups', 'RemoveRolesAndGroups', 'DeleteUser', 'DisableUser')]
        [string]$Action,
        [datetime]$Expiration,
        [datetime]$StartDate,
        [string]$Reason = 'No reason provided',
        $Headers,
        [string]$APIName = 'Set-CIPPUserJITAdmin',
        [string]$ApprovalRequestId
    )

    # Grants and destructive expiry (delete/disable) run with app-only Graph credentials, usually from
    # a scheduled task, so both re-authorise the caller here instead of trusting the scheduling-time gate.
    $IsGrantAction = $Action -in @('AddRoles', 'AddGroups', 'AddRolesAndGroups')
    $IsDestructiveAction = $Action -in @('DeleteUser', 'DisableUser')
    if ($IsGrantAction -or $IsDestructiveAction) {
        $Operation = if ($IsGrantAction) { 'elevation' } else { $Action }
        if (-not $Headers) {
            $Message = "Blocked JIT Admin $Operation of $($User.UserPrincipalName): caller identity headers are required for role or group grants and account delete/disable"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }

        # In a scheduled task the Headers are replayed from the task parameters, which the task
        # author controls. Only trust them when they match the principal stamped on the task from
        # the live request that created it.
        $ScheduledTaskId = if ($script:CippScheduledTaskIdStorage) { $script:CippScheduledTaskIdStorage.Value } else { $null }
        if (-not [string]::IsNullOrWhiteSpace($ScheduledTaskId)) {
            $ScheduledTask = $null
            try {
                $TaskTable = Get-CIPPTable -tablename 'ScheduledTasks'
                $SafeTaskId = ConvertTo-CIPPODataFilterValue -Value $ScheduledTaskId -Type String
                $ScheduledTask = Get-CIPPAzDataTableEntity @TaskTable -Filter "PartitionKey eq 'ScheduledTask' and RowKey eq '$SafeTaskId'" | Select-Object -First 1
            } catch {
                $ScheduledTask = $null
            }
            $HeaderPrincipalHash = Get-CIPPHeaderPrincipalHash -Headers $Headers
            if ([string]::IsNullOrWhiteSpace($ScheduledTask.CreatingPrincipalHash) -or -not $HeaderPrincipalHash -or $ScheduledTask.CreatingPrincipalHash -ne $HeaderPrincipalHash) {
                $Message = "Blocked JIT Admin $Operation of $($User.UserPrincipalName): scheduled task $ScheduledTaskId has no verified creating principal matching its caller headers"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                throw $Message
            }
        }
    }

    if ($IsDestructiveAction) {
        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        # The delete/disable below pastes the UPN into the Graph path unencoded; a path or fragment
        # character would make it act on a different object than the one authorised here.
        $Refusal = if ("$($User.UserPrincipalName)" -match '[/?#\\]|(\.\.)' -or [string]::IsNullOrWhiteSpace($User.UserPrincipalName)) {
            'target user must be an object id or a plain user principal name'
        } elseif ($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) {
            'calling principal roles could not be determined'
        } elseif ($AllowedRoles.PSObject.Properties.Name -contains 'CanAssignDirectoryRoles' -and -not $AllowedRoles.CanAssignDirectoryRoles) {
            'caller does not hold Identity.Role.ReadWrite'
        }
        if (-not $Refusal -and $AllowedRoles.Restricted) {
            # A capped operator may only delete/disable an account that holds no directory role
            # outside their JIT Role Template (e.g. the JIT account they created), never a wider admin.
            # PIM-eligible and PIM-active assignments count as held: an eligible Global Administrator
            # has no directoryRole membership until activation.
            try {
                $EncodedTarget = [System.Uri]::EscapeDataString([string]$User.UserPrincipalName)
                $HeldRoles = @(New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$EncodedTarget/transitiveMemberOf/microsoft.graph.directoryRole?`$select=roleTemplateId" -tenantid $TenantFilter -ErrorAction Stop)
                $TargetObjectId = [guid]::Empty
                if (-not [guid]::TryParse([string](New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/users/$EncodedTarget`?`$select=id" -tenantid $TenantFilter -ErrorAction Stop).id, [ref]$TargetObjectId)) {
                    throw 'target object id could not be resolved'
                }
                $PimRoleIds = foreach ($PimCollection in @('roleAssignmentScheduleInstances', 'roleEligibilityScheduleInstances')) {
                    try {
                        (New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/roleManagement/directory/$PimCollection`?`$filter=principalId eq '$($TargetObjectId.ToString('D'))'&`$select=roleDefinitionId" -tenantid $TenantFilter -AsApp $true -ErrorAction Stop).roleDefinitionId
                    } catch {
                        # Without an Entra ID P2 / Governance licence there are no PIM schedules to activate.
                        if ($_.Exception.Message -notmatch 'AadPremiumLicenseRequired|Entra ID P2|Premium P2') { throw }
                    }
                }
                $ForbiddenHeld = @(@($HeldRoles.roleTemplateId) + @($PimRoleIds) | Where-Object { $_ -and $AllowedRoles.AllowedRoleIds -notcontains $_ } | Sort-Object -Unique)
                if ($ForbiddenHeld.Count -gt 0) {
                    $Refusal = "target holds directory role(s) outside the caller's JIT Role Template ($($ForbiddenHeld -join ', '))"
                }
            } catch {
                $Refusal = "target directory roles could not be read: $($_.Exception.Message)"
            }
        }
        if ($Refusal) {
            $Message = "Blocked JIT Admin $Action of $($User.UserPrincipalName): $Refusal"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }
    }

    if ($IsGrantAction) {
        # Role and group ids are pasted into Graph paths — reject anything that is not a GUID.
        $InvalidGrantIds = [System.Collections.Generic.List[string]]::new()
        $NormalizedRoles = [System.Collections.Generic.List[string]]::new()
        $NormalizedGroups = [System.Collections.Generic.List[string]]::new()
        foreach ($RoleCandidate in @($Roles)) {
            if (-not $RoleCandidate) { continue }
            $Parsed = [guid]::Empty
            if (-not [guid]::TryParse([string]$RoleCandidate, [ref]$Parsed)) {
                $InvalidGrantIds.Add([string]$RoleCandidate)
            } else {
                $NormalizedRoles.Add($Parsed.ToString('D'))
            }
        }
        foreach ($GroupCandidate in @($Groups)) {
            if (-not $GroupCandidate) { continue }
            $Parsed = [guid]::Empty
            if (-not [guid]::TryParse([string]$GroupCandidate, [ref]$Parsed)) {
                $InvalidGrantIds.Add([string]$GroupCandidate)
            } else {
                $NormalizedGroups.Add($Parsed.ToString('D'))
            }
        }
        if ($InvalidGrantIds.Count -gt 0) {
            $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): role/group id(s) must be GUIDs ($($InvalidGrantIds -join ', '))"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }
        $Roles = @($NormalizedRoles)
        $Groups = @($NormalizedGroups)

        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        if ($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) {
            $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): calling principal roles could not be determined"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }
        # Scheduler-only / settings-only roles must not grant directory roles just because they
        # have no JIT template. Require Identity.Role.ReadWrite (or admin) on the write path.
        if ($AllowedRoles.PSObject.Properties.Name -contains 'CanAssignDirectoryRoles' -and -not $AllowedRoles.CanAssignDirectoryRoles) {
            $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): caller does not hold Identity.Role.ReadWrite"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
            throw $Message
        }
        if ($AllowedRoles.Restricted) {
            if ($Action -in @('AddGroups', 'AddRolesAndGroups') -and @($Groups).Where({ $_ }).Count -gt 0) {
                $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): group membership elevation is not permitted for template-restricted callers"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                throw $Message
            }
            $ForbiddenRoles = @($Roles | Where-Object { $_ -and $AllowedRoles.AllowedRoleIds -notcontains $_ })
            if ($ForbiddenRoles.Count -gt 0) {
                $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): role(s) outside the JIT Role Template allow-list ($($ForbiddenRoles -join ', '))"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                throw $Message
            }
        }

        if (Get-CIPPJITAdminApprovalRequirement -Roles $Roles -TenantFilter $TenantFilter -GroupOrTapElevation:($Action -in @('AddGroups', 'AddRolesAndGroups') -and @($Groups).Where({ $_ }).Count -gt 0)) {
            $ApprovalTable = Get-CIPPTable -TableName 'JITAdminRequests'
            $ParsedId = [guid]::Empty
            $Approval = if ([guid]::TryParse($ApprovalRequestId, [ref]$ParsedId)) {
                Get-CIPPAzDataTableEntity @ApprovalTable -Filter "PartitionKey eq 'JITAdminRequest' and RowKey eq '$ParsedId'"
            }
            $Covered = $Approval.State -eq 'Completed' -and $Approval.Tenant -eq $TenantFilter -and $Approval.TargetUser -eq $User.UserPrincipalName -and
                @($Roles).Where({ $_ -and $_ -notin @($Approval.RoleIds | ConvertFrom-Json) }).Count -eq 0 -and
                @($Groups).Where({ $_ -and $_ -notin @($Approval.GroupIds | ConvertFrom-Json) }).Count -eq 0
            if (-not $Covered) {
                $Message = "Blocked JIT Admin elevation of $($User.UserPrincipalName): no approved JIT Admin request covers it"
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                throw $Message
            }
        }
    }

    if ($PSCmdlet.ShouldProcess("User: $($User.UserPrincipalName)", "Action: $Action")) {
        if ($Action -ne 'Create') {
            $UserObj = New-GraphGetRequest -Uri "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)" -tenantid $TenantFilter
        }

        switch ($Action) {
            'Create' {
                $Password = New-passwordString
                $Schema = Get-CIPPSchemaExtensions | Where-Object { $_.id -match '_cippUser' } | Select-Object -First 1

                $Body = @{
                    givenName         = $User.FirstName
                    surname           = $User.LastName
                    accountEnabled    = $true
                    displayName       = $User.FirstName + ' ' + $User.LastName
                    userPrincipalName = $User.UserPrincipalName
                    mailNickname      = $User.UserPrincipalName.Split('@')[0]
                    passwordProfile   = @{
                        forceChangePasswordNextSignIn        = $true
                        forceChangePasswordNextSignInWithMfa = $false
                        password                             = $Password
                    }
                    "$($Schema.id)"   = @{
                        jitAdminEnabled    = $false
                        jitAdminExpiration = $Expiration.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                        jitAdminStartDate  = if ($StartDate) { $StartDate.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { $null }
                        jitAdminReason     = $Reason
                        jitAdminCreatedBy  = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                    }
                }
                if (-not [string]::IsNullOrWhiteSpace($User.UsageLocation)) {
                    $Body.usageLocation = $User.UsageLocation
                }
                $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                try {
                    $NewUser = New-GraphPOSTRequest -type POST -Uri 'https://graph.microsoft.com/beta/users' -Body $Json -tenantid $TenantFilter
                    #PWPush
                    $PasswordLink = New-PwPushLink -Payload $Password
                    if ($PasswordLink) {
                        $Password = $PasswordLink
                    }
                    $LogData = @{
                        UserPrincipalName = $User.UserPrincipalName
                        Action            = 'Create'
                        Reason            = $Reason
                        StartDate         = if ($StartDate) { $StartDate.ToString('o') } else { (Get-Date).ToString('o') }
                        Expiration        = $Expiration.ToString('o')
                        ExpirationUTC     = $Expiration.ToUniversalTime().ToString('o')
                        CreatedBy         = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                    }
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Created JIT Admin user: $($User.UserPrincipalName). Reason: $Reason" -Sev 'Info' -LogData $LogData
                    [PSCustomObject]@{
                        id                = $NewUser.id
                        userPrincipalName = $NewUser.userPrincipalName
                        password          = $Password
                    }
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-Information "Error creating user: $ErrorMessage"
                    throw $ErrorMessage
                }
            }
            'AddRoles' {
                if ($Roles) {
                    $Roles | ForEach-Object {
                        try {
                            # Activate the directory role if not already active
                            try {
                                $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles" -tenantid $TenantFilter -body (@{ roleTemplateId = $_ } | ConvertTo-Json) -ErrorAction SilentlyContinue
                            } catch {}
                            $Body = @{
                                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                            }
                            $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                            $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$($_)')/members/`$ref" -tenantid $TenantFilter -body $Json -ErrorAction SilentlyContinue
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to add role $($_) to user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                $UserEnabled = (New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)?`$select=accountEnabled" -tenantid $TenantFilter).accountEnabled
                if (-not $UserEnabled) {
                    $Body = @{
                        accountEnabled = $true
                    }
                    $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                    try {
                        New-GraphPOSTRequest -type PATCH -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)" -tenantid $TenantFilter -body $Json | Out-Null
                    } catch {
                        Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to enable user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                    }
                }
                $CreatedBy = if ($Headers) {
                    ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails
                } else { 'Unknown' }

                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Enabled -Expiration $Expiration -StartDate $StartDate -Reason $Reason -CreatedBy $CreatedBy | Out-Null
                $Message = "Added admin roles to user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                $LogData = @{
                    UserPrincipalName = $UserObj.userPrincipalName
                    UserId            = $UserObj.id
                    DisplayName       = $UserObj.displayName
                    Action            = 'AddRoles'
                    Roles             = $Roles
                    Reason            = $Reason
                    StartDate         = if ($StartDate) { $StartDate.ToString('o') } else { (Get-Date).ToString('o') }
                    Expiration        = $Expiration.ToString('o')
                    ExpirationUTC     = $Expiration.ToUniversalTime().ToString('o')
                    CreatedBy         = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                }
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info' -LogData $LogData
                return "Added admin roles to user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
            }
            'AddGroups' {
                if ($Groups) {
                    foreach ($GroupId in $Groups) {
                        try {
                            $Body = @{
                                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                            }
                            $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                            $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/groups/$GroupId/members/`$ref" -tenantid $TenantFilter -body $Json -ErrorAction SilentlyContinue
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to add user $($UserObj.userPrincipalName) to group $GroupId`: $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                $CreatedBy = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Enabled -Expiration $Expiration -StartDate $StartDate -Reason $Reason -CreatedBy $CreatedBy | Out-Null
                $Message = "Added group memberships for user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'AddRolesAndGroups' {
                # Add roles
                if ($Roles) {
                    $Roles | ForEach-Object {
                        try {
                            # Activate the directory role if not already active
                            try {
                                $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles" -tenantid $TenantFilter -body (@{ roleTemplateId = $_ } | ConvertTo-Json) -ErrorAction SilentlyContinue
                            } catch {}
                            $Body = @{
                                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                            }
                            $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                            $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$($_)')/members/`$ref" -tenantid $TenantFilter -body $Json -ErrorAction SilentlyContinue
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to add role $($_) to user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                # Add groups
                if ($Groups) {
                    foreach ($GroupId in $Groups) {
                        try {
                            $Body = @{
                                '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                            }
                            $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                            $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/groups/$GroupId/members/`$ref" -tenantid $TenantFilter -body $Json -ErrorAction SilentlyContinue
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to add group $GroupId to user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                $UserEnabled = (New-GraphGetRequest -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)?`$select=accountEnabled" -tenantid $TenantFilter).accountEnabled
                if (-not $UserEnabled) {
                    $Body = @{ accountEnabled = $true }
                    $Json = ConvertTo-Json -Depth 5 -InputObject $Body
                    try {
                        New-GraphPOSTRequest -type PATCH -uri "https://graph.microsoft.com/beta/users/$($UserObj.id)" -tenantid $TenantFilter -body $Json | Out-Null
                    } catch {
                        Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to enable user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                    }
                }
                $CreatedBy = if ($Headers) { ([System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Headers.'x-ms-client-principal')) | ConvertFrom-Json).userDetails } else { 'Unknown' }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Enabled -Expiration $Expiration -StartDate $StartDate -Reason $Reason -CreatedBy $CreatedBy | Out-Null
                $Message = "Added admin roles and group memberships for user $($UserObj.displayName) ($($UserObj.userPrincipalName)). Reason: $Reason"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'RemoveRoles' {
                if ($Roles) {
                    $Roles | ForEach-Object {
                        try {
                            $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$($_)')/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to remove role $($_) from user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Clear | Out-Null
                $Message = "Removed admin roles from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return "Removed admin roles from user $($UserObj.displayName)"
            }
            'RemoveGroups' {
                if ($Groups) {
                    foreach ($GroupId in $Groups) {
                        try {
                            $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/groups/$GroupId/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to remove user $($UserObj.userPrincipalName) from group $GroupId`: $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Clear | Out-Null
                $Message = "Removed group memberships from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'RemoveRolesAndGroups' {
                # Remove roles
                if ($Roles) {
                    $Roles | ForEach-Object {
                        try {
                            $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$($_)')/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to remove role $($_) from user $($UserObj.userPrincipalName): $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                # Remove groups
                if ($Groups) {
                    foreach ($GroupId in $Groups) {
                        try {
                            $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/groups/$GroupId/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                        } catch {
                            Write-LogMessage -API $APIName -tenant $TenantFilter -message "Failed to remove user $($UserObj.userPrincipalName) from group $GroupId`: $($_.Exception.Message)" -Sev 'Error'
                        }
                    }
                }
                Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $UserObj.id -Clear | Out-Null
                $Message = "Removed admin roles and group memberships from user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                return $Message
            }
            'DeleteUser' {
                try {
                    $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/users/$($UserObj.userPrincipalName)" -tenantid $TenantFilter
                    $Message = "Deleted user $($UserObj.displayName) ($($UserObj.userPrincipalName)) with id $($UserObj.id)"
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                    return $Message
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Error deleting user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage" -Sev 'Error'
                    throw "Error deleting user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage"
                }
            }
            'DisableUser' {
                $Body = @{
                    accountEnabled = $false
                }
                $Json = ConvertTo-Json -Depth 5 -InputObject $Body -Compress
                try {
                    Write-Information "Disabling user $($UserObj.displayName) ($($User.UserPrincipalName))"
                    Write-Information $Json
                    Write-Information "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)"
                    $null = New-GraphPOSTRequest -type PATCH -uri "https://graph.microsoft.com/beta/users/$($User.UserPrincipalName)" -tenantid $TenantFilter -body $Json
                    Set-CIPPUserJITAdminProperties -TenantFilter $TenantFilter -UserId $User.UserPrincipalName -Clear | Out-Null
                    $Message = "Disabled user $($UserObj.displayName) ($($UserObj.userPrincipalName))"
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
                    return $Message
                } catch {
                    $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
                    Write-LogMessage -Headers $Headers -API $APIName -tenant $TenantFilter -message "Error disabling user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage" -Sev 'Error'
                    throw "Error disabling user $($UserObj.displayName) ($($UserObj.userPrincipalName)): $ErrorMessage"
                }
            }
        }
    }
}
