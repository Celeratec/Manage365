function Invoke-ExecExoAllowlistedCmdlet {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.Security.ReadWrite
    .DESCRIPTION
        Runs one allowlisted Exchange cmdlet. Any other cmdlet or parameter returns 403 and is audited. Requires tenantFilter, ticketNumber (6 to 8 digits), and dryRun.
        Set-HostedContentFilterPolicy also requires Exchange.SpamFilter.ReadWrite.
        Set-Mailbox: Identity and CustomAttribute1 through CustomAttribute15.
        New-ServicePrincipal: AppId, ObjectId, ServiceId, DisplayName.
        New-ManagementScope: Name and RecipientRestrictionFilter (1024 characters max).
        New-ManagementRoleAssignment: App, Role, CustomResourceScope, Name. Role must be exactly Application Mail.Read, Application Calendars.Read, or Application Mail.ReadBasic.
        Remove-ManagementRoleAssignment: Identity. Remove-ServicePrincipal: Identity. Remove-ManagementScope: Identity.
        Test-ServicePrincipalAuthorization: Identity and Resource. Test-ApplicationAccessPolicy: Identity and AppId.
        Enable-OrganizationCustomization takes no parameters. Set-AdminAuditLogConfig: UnifiedAuditLogIngestionEnabled boolean.
        Set-MailboxJunkEmailConfiguration: Identity, TrustedSendersAndDomains, and BlockedSendersAndDomains. TrustedSendersToAdd and BlockedSendersToAdd are rejected.
        Set-AcceptedDomain: Identity (domain name, 1-253 characters, no leading/trailing whitespace, no control characters, each label ≤63 characters) and DomainType (Authoritative, InternalRelay, or ExternalRelay).
        Set-DkimSigningConfig: Identity (domain name, same constraints as Set-AcceptedDomain) and Enabled (true/false/1/0, coerced to bool).
        Disable-Mailbox: Identity, Archive (must be true), and Confirm (must be false). Only archive disable is allowed; full mailbox disable is rejected.
        Set-TransportRule: Identity plus Mode (Audit|AuditAndNotify|Enforce) and/or Priority (integer >= 0). Also requires Exchange.TransportRule.ReadWrite; dryRun defaults to true for transport-rule cmdlets.
        Enable-TransportRule / Disable-TransportRule: Identity only; same TransportRule role and dryRun default.
        Set-MalwareFilterPolicy: Identity (1-256 characters, ASCII letters/digits/space/dot/underscore/parentheses/hyphen [A-Za-z0-9 ._()-] only; accepts policy GUID without braces; rejects names with apostrophes, ampersands, commas, plus signs, non-English letters), EnableInternalSenderAdminNotifications (boolean), InternalSenderAdminAddress (SMTP address), EnableExternalSenderAdminNotifications (boolean), ExternalSenderAdminAddress (SMTP address). Requires at least one parameter besides Identity. If an Enable*Notifications is true, the matching *AdminAddress is required. Rejects all other parameters (FileTypes, EnableFileFilter, FileTypeAction, QuarantineTag, ZapEnabled, etc.).
        Set-HostedContentFilterPolicy: Identity (same constraints as Set-MalwareFilterPolicy) plus only the 15 Advanced Spam Filter (ASF) parameters: MarkAsSpamEmbedTagsInHtml, MarkAsSpamEmptyMessages, MarkAsSpamFormTagsInHtml, MarkAsSpamFramesInHtml, MarkAsSpamFromAddressAuthFail, MarkAsSpamJavaScriptInHtml, MarkAsSpamNdrBackscatter, MarkAsSpamObjectTagsInHtml, MarkAsSpamSensitiveWordList, MarkAsSpamSpfRecordHardFail, MarkAsSpamWebBugsInHtml, IncreaseScoreWithBizOrInfoUrls, IncreaseScoreWithImageLinks, IncreaseScoreWithNumericIps, IncreaseScoreWithRedirectToOtherPort. Values must be exactly On, Off, or Test (case-insensitive, no surrounding whitespace). Three parameters (MarkAsSpamFromAddressAuthFail, MarkAsSpamNdrBackscatter, MarkAsSpamSpfRecordHardFail) accept only On or Off. Requires at least one ASF parameter besides Identity. Rejects all other parameters (SpamAction, BulkThreshold, QuarantineTag, MarkAsSpamBulkMail, etc.).
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $CmdletPeek = [string]$Request.Body.Cmdlet
    $TransportCmdlets = @('Set-TransportRule', 'Enable-TransportRule', 'Disable-TransportRule')
    $DefaultDryRunCmdlets = $TransportCmdlets + @('Set-HostedContentFilterPolicy')
    if ($CmdletPeek -in $DefaultDryRunCmdlets) {
        $Gate = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite -DefaultDryRun
    } else {
        $Gate = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite
    }
    if (-not $Gate.Ok) {
        $Headers = @{}
        if ($Gate.StatusCode -eq 429) { $Headers['Retry-After'] = [string]$Gate.RetryAfter }
        return [HttpResponseContext]@{ StatusCode = $Gate.StatusCode; Headers = $Headers; Body = @{ Results = $Gate.Message; Status = 'Failed' } }
    }

    $Cmdlet = [string]$Request.Body.Cmdlet
    $Plan = Get-CIPPExoAllowlistedCmdletPlan -Cmdlet $Cmdlet -Parameters $Request.Body.Parameters
    if (-not $Plan.Allowed) {
        $Code = if ($Plan.Reason -match 'not on the allowlist|not allowed on') { [HttpStatusCode]::Forbidden } else { [HttpStatusCode]::BadRequest }
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result $Plan.Reason
        return [HttpResponseContext]@{ StatusCode = $Code; Body = @{ Results = $Plan.Reason; Status = 'Failed'; AuditId = $AuditId } }
    }

    # Helper function to check if user has a specific permission scoped to the target tenant
    function Test-CippExoPermissionScope {
        param(
            [Parameter(Mandatory = $true)]
            [string]$RequiredPermission,
            
            [Parameter(Mandatory = $true)]
            [string]$TenantFilter,
            
            [Parameter(Mandatory = $true)]
            [string]$PermissionName
        )
        
        if (-not $script:CippAccessUserContext) {
            return @{ Allowed = $false; Reason = "Access context not available. $PermissionName permission cannot be verified." }
        }
        
        $UserRoles = @($script:CippAccessUserContext.Roles | Where-Object { $_ })
        if ($UserRoles.Count -eq 0) {
            return @{ Allowed = $false; Reason = "No roles found. $RequiredPermission permission is required." }
        }
        
        # Load base roles configuration
        if (-not $script:CIPPBaseRoles) {
            try {
                if ($env:CIPPRootPath) {
                    $script:CIPPBaseRoles = [System.IO.File]::ReadAllText((Join-Path $env:CIPPRootPath 'Config\cipp-roles.json')) | ConvertFrom-Json
                }
            } catch {
                # If config can't be loaded, use minimal defaults
                $script:CIPPBaseRoles = $null
            }
        }
        $DefaultRoles = @('superadmin', 'admin', 'editor', 'readonly', 'anonymous', 'authenticated')
        
        # Determine base role
        $BaseRole = $null
        if ($script:CIPPBaseRoles) {
            if ($UserRoles -contains 'superadmin') {
                $BaseRole = $script:CIPPBaseRoles.PSObject.Properties | Where-Object { $_.Name -eq 'superadmin' } | Select-Object -First 1
            } elseif ($UserRoles -contains 'admin') {
                $BaseRole = $script:CIPPBaseRoles.PSObject.Properties | Where-Object { $_.Name -eq 'admin' } | Select-Object -First 1
            } elseif ($UserRoles -contains 'editor') {
                $BaseRole = $script:CIPPBaseRoles.PSObject.Properties | Where-Object { $_.Name -eq 'editor' } | Select-Object -First 1
            } elseif ($UserRoles -contains 'readonly') {
                $BaseRole = $script:CIPPBaseRoles.PSObject.Properties | Where-Object { $_.Name -eq 'readonly' } | Select-Object -First 1
            }
        } else {
            # If no base roles config, use simple permission checking for base roles
            if ($UserRoles -contains 'superadmin' -or $UserRoles -contains 'admin') {
                # Superadmin and admin have all permissions
                return @{ Allowed = $true; Reason = "Access granted via $($UserRoles[0]) role" }
            }
            # Anonymous and authenticated roles have no permissions
            if ($UserRoles -contains 'anonymous' -or $UserRoles -contains 'authenticated') {
                return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require proper authentication and authorization." }
            }
        }
        
        # Check base role permission
        if ($null -ne $BaseRole) {
            $BaseRoleAllowed = $false
            foreach ($Include in $BaseRole.Value.include) {
                if ($RequiredPermission -like $Include) {
                    $BaseRoleAllowed = $true
                    break
                }
            }
            foreach ($Exclude in $BaseRole.Value.exclude) {
                if ($RequiredPermission -like $Exclude) {
                    $BaseRoleAllowed = $false
                    break
                }
            }
            if (-not $BaseRoleAllowed) {
                return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require $RequiredPermission." }
            }
            
            # For superadmin and admin, bypass tenant-specific checks
            if ($BaseRole.Name -in @('superadmin', 'admin')) {
                return @{ Allowed = $true; Reason = $null }
            }
        }
        
        # Check for anonymous or authenticated roles (which have no permissions for write operations)
        if ($UserRoles -contains 'anonymous' -or $UserRoles -contains 'authenticated') {
            return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require proper authentication and authorization." }
        }
        
        # Check custom roles with tenant scoping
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
            
            # If no custom role permissions loaded, fall back to checking Get-CippRequestAllowedPermissions
            if (-not $PermissionSet -or $PermissionSet.Count -eq 0) {
                try {
                    $AllowedPerms = @(Get-CippRequestAllowedPermissions)
                    $HasPermission = $false
                    foreach ($Perm in $AllowedPerms) {
                        if ($Perm -match [regex]::Escape($RequiredPermission)) {
                            $HasPermission = $true
                            break
                        }
                    }
                    if (-not $HasPermission) {
                        return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require $RequiredPermission." }
                    }
                    return @{ Allowed = $true; Reason = $null }
                } catch {
                    return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require $RequiredPermission." }
                }
            }
            
            # Find roles that grant the required permission
            $GrantingRoles = @(foreach ($Role in $PermissionSet) {
                if (@($Role.Permissions).Where({ $_ -match [regex]::Escape($RequiredPermission) }, 'First').Count -gt 0) { $Role }
            })
            
            if ($GrantingRoles.Count -eq 0) {
                return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require $RequiredPermission." }
            }
            
            # Load tenants list for scope resolution
            $Tenants = @(try { Get-Tenants -IncludeErrors } catch { @() })
            
            # Check if any granting role covers the target tenant
            $TenantCovered = $false
            foreach ($Role in $GrantingRoles) {
                if (Test-CippRoleTenantScope -Role $Role -TenantFilter $TenantFilter -Tenants $Tenants -ApiRole $RequiredPermission) {
                    $TenantCovered = $true
                    break
                }
            }
            
            if (-not $TenantCovered) {
                # Determine tenant name for error message
                $TenantName = if ($TenantFilter -eq 'AllTenants') {
                    'all tenants'
                } else {
                    $Tenant = $Tenants | Where-Object { $_.customerId -eq $TenantFilter -or $_.defaultDomainName -eq $TenantFilter } | Select-Object -First 1
                    $Tenant.defaultDomainName ?? $TenantFilter
                }
                return @{ Allowed = $false; Reason = "$PermissionName cmdlets through ExecExoAllowlistedCmdlet require $RequiredPermission for $TenantName." }
            }
        }
        
        return @{ Allowed = $true; Reason = $null }
    }

    # Check Exchange.TransportRule.ReadWrite permission with tenant scope
    if ($Cmdlet -in $TransportCmdlets) {
        $PermCheck = Test-CippExoPermissionScope -RequiredPermission 'Exchange.TransportRule.ReadWrite' -TenantFilter $Gate.Tenant -PermissionName 'Transport-rule'
        if (-not $PermCheck.Allowed) {
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result $PermCheck.Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = $PermCheck.Reason; Status = 'Failed'; AuditId = $AuditId } }
        }
    }

    # Check Exchange.SpamFilter.ReadWrite permission with tenant scope
    if ($Cmdlet -eq 'Set-HostedContentFilterPolicy') {
        $PermCheck = Test-CippExoPermissionScope -RequiredPermission 'Exchange.SpamFilter.ReadWrite' -TenantFilter $Gate.Tenant -PermissionName 'Set-HostedContentFilterPolicy'
        if (-not $PermCheck.Allowed) {
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result $PermCheck.Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::Forbidden; Body = @{ Results = $PermCheck.Reason; Status = 'Failed'; AuditId = $AuditId } }
        }
    }

    function Get-CIPPTransportRuleProjection {
        param($Rule)
        return [pscustomobject]@{
            Name            = [string]$Rule.Name
            Guid            = [string]$Rule.Guid
            Priority        = [int]$Rule.Priority
            State           = [string]$Rule.State
            Mode            = [string]$Rule.Mode
            RuleErrorAction = [string]$Rule.RuleErrorAction
        }
    }

    $Before = $null
    $BeforeList = $null
    $Rollback = $null
    $BeforeReadException = $false
    $BeforeReadError = $null
    if ($Cmdlet -eq 'Set-TransportRule') {
        try {
            $AllRules = @(New-ExoRequest -tenantid $Gate.Tenant -cmdlet 'Get-TransportRule' -cmdParams @{} -useSystemMailbox $true)
        } catch {
            $AllRules = @()
        }
        $BeforeList = @($AllRules | ForEach-Object { Get-CIPPTransportRuleProjection $_ } | Sort-Object Priority, Name)
        $Target = $AllRules | Where-Object {
            [string]$_.Guid -eq $Plan.Parameters.Identity -or [string]$_.Name -eq $Plan.Parameters.Identity -or [string]$_.Identity -eq $Plan.Parameters.Identity
        } | Select-Object -First 1
        if (-not $Target) {
            $Reason = 'Transport rule not found.'
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $BeforeList -DryRun $Gate.WhatIf -Result $Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId; Before = $BeforeList } }
        }
        $Before = Get-CIPPTransportRuleProjection $Target
        if ($Plan.Parameters.ContainsKey('Priority')) {
            $N = $BeforeList.Count
            if ($Plan.Parameters.Priority -gt ($N - 1) -or $Plan.Parameters.Priority -lt 0) {
                $Reason = "Priority must be between 0 and $($N - 1) for $N existing rules."
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $BeforeList -DryRun $Gate.WhatIf -Result $Reason
                return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId; Before = $BeforeList } }
            }
            $Before = $BeforeList
        }
        $SameMode = (-not $Plan.Parameters.ContainsKey('Mode')) -or ([string]$Target.Mode -eq [string]$Plan.Parameters.Mode)
        $SamePri = (-not $Plan.Parameters.ContainsKey('Priority')) -or ([int]$Target.Priority -eq [int]$Plan.Parameters.Priority)
        if ($SameMode -and $SamePri) {
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $Gate.WhatIf -Result 'NoChange'
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::OK
                Body       = @{ Results = 'No change.'; Status = 'Success'; AuditId = $AuditId; Before = $Before; After = $Before; WhatIfPlan = @() }
            }
        }
        $RollbackParams = @{ Identity = $Plan.Parameters.Identity }
        if ($Plan.Parameters.ContainsKey('Mode')) { $RollbackParams.Mode = [string]$Target.Mode }
        if ($Plan.Parameters.ContainsKey('Priority')) { $RollbackParams.Priority = [int]$Target.Priority }
        $Rollback = @{ Cmdlet = 'Set-TransportRule'; Parameters = $RollbackParams }
    } elseif ($Cmdlet -like 'Set-*' -or $Cmdlet -like 'Remove-*' -or $Cmdlet -like 'Disable-*' -or $Cmdlet -eq 'Enable-TransportRule') {
        $GetCmdlet = if ($Cmdlet -eq 'Enable-TransportRule') { 'Get-TransportRule' } else { $Cmdlet -replace '^(Set|Remove|Disable|Enable)-', 'Get-' }
        try {
            $GetParams = @{}
            if ($Plan.Parameters.ContainsKey('Identity')) { $GetParams.Identity = $Plan.Parameters.Identity }
            $Before = New-ExoRequest -tenantid $Gate.Tenant -cmdlet $GetCmdlet -cmdParams $GetParams -useSystemMailbox $true
        } catch {
            $Before = $null
            $BeforeReadException = $true
            $BeforeReadError = "Could not read state: $($_.Exception.Message -replace '[\r\n]+', ' ')"
        }
        if ($Cmdlet -in @('Enable-TransportRule', 'Disable-TransportRule') -and $null -eq $Before) {
            $Reason = 'Transport rule not found.'
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result $Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId } }
        }
        if ($Cmdlet -in @('Enable-TransportRule', 'Disable-TransportRule')) {
            # Derive rollback from actual Before state, not from requested action
            # If rule is already in requested state, there's no state change to roll back
            $BeforeState = [string]$Before.State
            $RequestedAction = if ($Cmdlet -eq 'Enable-TransportRule') { 'Enabled' } else { 'Disabled' }
            if ($BeforeState -ne $RequestedAction) {
                $Rollback = @{
                    Cmdlet     = $(if ($BeforeState -eq 'Enabled') { 'Enable-TransportRule' } else { 'Disable-TransportRule' })
                    Parameters = @{ Identity = $Plan.Parameters.Identity }
                }
            }
        }
    }

    if ($Cmdlet -eq 'Disable-Mailbox' -and $Plan.Parameters.Archive -eq $true) {
        if ($null -eq $Before) {
            $Reason = 'Failed to read mailbox state. Verify the Identity and tenant permissions.'
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $Gate.WhatIf -Result $Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId; Before = $Before } }
        }
        $HasArchive = $false
        $ParsedGuid = [guid]::Empty
        $HasValidGuid = [guid]::TryParse($Before.ArchiveGuid, [ref]$ParsedGuid) -and $ParsedGuid -ne [guid]::Empty
        $HasActiveArchive = $Before.ArchiveStatus -eq 'Active' -or $null -ne $Before.ArchiveDatabase
        if ($HasValidGuid -and $HasActiveArchive) {
            $HasArchive = $true
        }
        if (-not $HasArchive) {
            $Reason = 'Mailbox has no active archive to disable (ArchiveGuid is not a valid non-zero GUID, or ArchiveStatus is not Active and ArchiveDatabase is null).'
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $Gate.WhatIf -Result $Reason
            return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId; Before = $Before } }
        }
    }

    $WhatIfPlan = @([pscustomobject]@{ Cmdlet = $Plan.Cmdlet; Parameters = $Plan.Parameters })
    if ($Cmdlet -eq 'Set-HostedContentFilterPolicy' -and $null -eq $Before) {
        $Reason = if ($BeforeReadError) { $BeforeReadError } else { 'Failed to read policy state. Verify the Identity and tenant permissions.' }
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $Gate.WhatIf -Result $Reason
        $Body = @{ Results = $Reason; Status = 'Failed'; AuditId = $AuditId; Before = $Before }
        if ($BeforeReadError) { $Body.BeforeReadError = $BeforeReadError }
        return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = $Body }
    }
    # Build rollback payload from Before values for changed parameters
    if ($Cmdlet -eq 'Set-HostedContentFilterPolicy' -and $null -ne $Before) {
        $RollbackParams = @{ Identity = $Plan.Parameters.Identity }
        $MissingKeys = @()
        foreach ($Key in $Plan.Parameters.Keys) {
            if ($Key -ne 'Identity') {
                if ($null -ne $Before.$Key) {
                    $RollbackParams[$Key] = [string]$Before.$Key
                } else {
                    $MissingKeys += $Key
                }
            }
        }
        if ($RollbackParams.Count -gt 1) {
            $Rollback = @{ Cmdlet = 'Set-HostedContentFilterPolicy'; Parameters = $RollbackParams }
            if ($MissingKeys.Count -gt 0) {
                $Rollback.RollbackIncomplete = $true
                $Rollback.MissingKeys = $MissingKeys
            }
        } elseif ($MissingKeys.Count -gt 0) {
            $Rollback = @{
                Cmdlet = 'Set-HostedContentFilterPolicy'
                Parameters = @{ Identity = $Plan.Parameters.Identity }
                RollbackIncomplete = $true
                MissingKeys = $MissingKeys
            }
        }
    }
    # Note: Set-HostedContentFilterPolicy has no weaker-protection guard (unlike ExecCustomMailFilterPolicy).
    # Turning ASF settings Off (e.g. MarkAsSpamSpfRecordHardFail=Off) on 'Default' or 'CIPP Default Spam Filter Policy'
    # is explicitly allowed under a ticket (ticket #3284453 use case). The ticket requirement and audit trail provide
    # accountability. A guard may be added in a future follow-up if the product team requires it.

    if ($Gate.WhatIf) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $true -Result 'DryRun'
        $Body = @{ Results = "Would run $Cmdlet"; Status = 'DryRun'; AuditId = $AuditId; Before = $Before; After = $null; WhatIfPlan = $WhatIfPlan }
        if ($null -ne $Rollback) { $Body.Rollback = $Rollback }
        return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body }
    }

    try {
        $After = New-ExoRequest -tenantid $Gate.Tenant -cmdlet $Plan.Cmdlet -cmdParams $Plan.Parameters -useSystemMailbox $true
        if ($Cmdlet -eq 'Set-TransportRule') {
            $AllAfter = @(New-ExoRequest -tenantid $Gate.Tenant -cmdlet 'Get-TransportRule' -cmdParams @{} -useSystemMailbox $true)
            $AfterList = @($AllAfter | ForEach-Object { Get-CIPPTransportRuleProjection $_ } | Sort-Object Priority, Name)
            $TargetAfter = $AllAfter | Where-Object {
                [string]$_.Guid -eq $Plan.Parameters.Identity -or [string]$_.Name -eq $Plan.Parameters.Identity -or [string]$_.Identity -eq $Plan.Parameters.Identity
            } | Select-Object -First 1
            if (-not $TargetAfter) {
                throw 'Transport rule missing after Set-TransportRule.'
            }
            if ($Plan.Parameters.ContainsKey('Mode') -and [string]$TargetAfter.Mode -ne [string]$Plan.Parameters.Mode) {
                throw "Mode mismatch after Set-TransportRule: expected $($Plan.Parameters.Mode), got $($TargetAfter.Mode)."
            }
            if ($Plan.Parameters.ContainsKey('Priority') -and [int]$TargetAfter.Priority -ne [int]$Plan.Parameters.Priority) {
                throw "Priority mismatch after Set-TransportRule: expected $($Plan.Parameters.Priority), got $($TargetAfter.Priority)."
            }
            # Other rules must keep Mode/State; relative order among non-targets preserved for Priority shifts
            if ($Plan.Parameters.ContainsKey('Priority')) {
                $BeforeByGuid = @{}
                foreach ($Row in @($BeforeList)) { $BeforeByGuid[[string]$Row.Guid] = $Row }
                foreach ($Row in $AfterList) {
                    if ([string]$Row.Guid -eq [string](Get-CIPPTransportRuleProjection $TargetAfter).Guid) { continue }
                    $Prev = $BeforeByGuid[[string]$Row.Guid]
                    if ($Prev -and ([string]$Prev.Mode -ne [string]$Row.Mode -or [string]$Prev.State -ne [string]$Row.State)) {
                        throw "Unexpected Mode/State change on rule $($Row.Name) after Priority update."
                    }
                }
                $After = $AfterList
            } else {
                $After = Get-CIPPTransportRuleProjection $TargetAfter
            }
        } elseif ($Cmdlet -like 'Disable-*' -and $Plan.Parameters.ContainsKey('Identity')) {
            try {
                $GetCmdlet = $Cmdlet -replace '^Disable-', 'Get-'
                $After = New-ExoRequest -tenantid $Gate.Tenant -cmdlet $GetCmdlet -cmdParams @{ Identity = $Plan.Parameters.Identity } -useSystemMailbox $true
            } catch {
                $After = $null
            }
        } elseif ($Cmdlet -eq 'Enable-TransportRule' -and $Plan.Parameters.ContainsKey('Identity')) {
            try {
                $After = New-ExoRequest -tenantid $Gate.Tenant -cmdlet 'Get-TransportRule' -cmdParams @{ Identity = $Plan.Parameters.Identity } -useSystemMailbox $true
            } catch {
                $After = $null
            }
        } elseif ($Cmdlet -eq 'Set-MalwareFilterPolicy' -and $Plan.Parameters.ContainsKey('Identity')) {
            try {
                $After = New-ExoRequest -tenantid $Gate.Tenant -cmdlet 'Get-MalwareFilterPolicy' -cmdParams @{ Identity = $Plan.Parameters.Identity } -useSystemMailbox $true
            } catch {
                $After = $null
                $AfterReadError = "Could not read state after Set-MalwareFilterPolicy: $($_.Exception.Message -replace '[\r\n]+', ' ')"
            }
        } elseif ($Cmdlet -eq 'Set-HostedContentFilterPolicy' -and $Plan.Parameters.ContainsKey('Identity')) {
            try {
                $After = New-ExoRequest -tenantid $Gate.Tenant -cmdlet 'Get-HostedContentFilterPolicy' -cmdParams @{ Identity = $Plan.Parameters.Identity } -useSystemMailbox $true
            } catch {
                $After = $null
                $AfterReadError = "Could not read state after Set-HostedContentFilterPolicy: $($_.Exception.Message -replace '[\r\n]+', ' ')"
            }
            if ($null -eq $After -and -not $AfterReadError) {
                $AfterReadError = 'Could not read state after Set-HostedContentFilterPolicy: no policy returned.'
            }
        }
        
        $Summary = "$Cmdlet completed for $($Gate.Tenant)."
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Gate.Tenant -message $Summary -Sev 'Info'
        $AuditResult = if ($AfterReadError) { "Success (After read failed: $AfterReadError)" } else { 'Success' }
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -After $After -DryRun $false -Result $AuditResult
        $Body = @{ Results = $Summary; Status = 'Success'; AuditId = $AuditId; Before = $Before; After = $After; WhatIfPlan = @() }
        if ($AfterReadError) { $Body.AfterReadError = $AfterReadError }
        if ($null -ne $Rollback) { $Body.Rollback = $Rollback }
        return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::OK; Body = $Body }
    } catch {
        $Message = $_.Exception.Message
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $false -Result $Message
        $Body = @{ Results = $Message; Status = 'Failed'; AuditId = $AuditId; Before = $Before }
        if ($null -ne $Rollback) { $Body.Rollback = $Rollback }
        return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::InternalServerError; Body = $Body }
    }
}
