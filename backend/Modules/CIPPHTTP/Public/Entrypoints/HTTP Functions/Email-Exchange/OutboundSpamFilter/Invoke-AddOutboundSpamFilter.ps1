Function Invoke-AddOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Creates a hosted outbound spam filter policy and its associated rule with comprehensive validation, cleanup, ticket gate, and audit.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = Get-CIPPRequestBag -Request $Request -Name Headers

    if (-not (Test-CIPPGuardedTenantWritesEnabled)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Forbidden
            Body       = @{ Results = 'Guarded tenant writes are disabled. Enable the GuardedTenantWrites feature flag.'; Status = 'Failed' }
        }
    }

    $RequestBody = ConvertTo-CIPPGuardedWriteHashtable -InputObject (Get-CIPPRequestBag -Request $Request -Name Body)
    if (-not $RequestBody) { $RequestBody = @{} }

    $SelectedTenants = $RequestBody.selectedTenants
    $Tenants = @()
    if ($null -ne $SelectedTenants) {
        # Support both [{ value = 'tenant' }] and { value = @('tenant') } shapes.
        $Tenants = @(($SelectedTenants).value | Where-Object { $_ })
        if ($Tenants.Count -eq 0 -and $SelectedTenants -isnot [System.Collections.IDictionary]) {
            $Tenants = @($SelectedTenants | ForEach-Object {
                    if ($_ -is [System.Collections.IDictionary] -or $_.PSObject.Properties['value']) { $_.value } else { $_ }
                } | Where-Object { $_ })
        }
    }

    $AllowedTenants = Test-CippAccess -Request $Request -TenantList
    if ($AllowedTenants -ne 'AllTenants') {
        $AllTenants = Get-Tenants -IncludeErrors
        $AllowedTenantList = $AllTenants | Where-Object { $_.customerId -in $AllowedTenants }
        $Tenants = $Tenants | Where-Object { $_ -in $AllowedTenantList.defaultDomainName }
    }

    $PolicyName = ConvertTo-CIPPOutboundSpamFilterName -Name $RequestBody.Name
    if ([string]::IsNullOrWhiteSpace($PolicyName)) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = 'Name is required' }
            })
    }

    $ValidationResult = Test-CIPPOutboundSpamFilterInput -Name $PolicyName `
        -RecipientLimitExternalPerHour $RequestBody.RecipientLimitExternalPerHour `
        -RecipientLimitInternalPerHour $RequestBody.RecipientLimitInternalPerHour `
        -RecipientLimitPerDay $RequestBody.RecipientLimitPerDay `
        -Priority $RequestBody.Priority `
        -From $RequestBody.From `
        -SenderDomainIs $RequestBody.SenderDomainIs `
        -FromMemberOf $RequestBody.FromMemberOf

    if (-not $ValidationResult.Ok) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = $ValidationResult.Message }
            })
    }
    if ($ValidationResult.Name) { $PolicyName = $ValidationResult.Name }

    if ($RequestBody.AutoForwardingMode -and $RequestBody.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = 'AutoForwardingMode must be Automatic, On, or Off' }
            })
    }

    if ($RequestBody.ActionWhenThresholdReached) {
        $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
        if ($RequestBody.ActionWhenThresholdReached -notin $AllowedActions) {
            return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::BadRequest
                    Body       = @{Results = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')" }
                })
        }
    }

    $ScopeCount = 0
    if ($RequestBody.From) { $ScopeCount++ }
    if ($RequestBody.SenderDomainIs) { $ScopeCount++ }
    if ($RequestBody.FromMemberOf) { $ScopeCount++ }

    if ($ScopeCount -eq 0) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = 'At least one rule scope parameter (From, SenderDomainIs, or FromMemberOf) is required to prevent tenant-wide application' }
            })
    }

    # Request-level ticket check so a missing/invalid ticket returns 400 instead of a bulk 500.
    $TicketProbe = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('ticketNumber', 'TicketNumber')
    if ([string]::IsNullOrWhiteSpace($TicketProbe) -or $TicketProbe -notmatch '^\d{6,8}$') {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = 'ticketNumber must be 6 to 8 digits.'; Status = 'Failed' }
            })
    }

    $Failed = 0
    $Result = foreach ($TenantFilter in $Tenants) {
        try {
            $ModifiedRequest = New-CIPPGuardedWriteModifiedRequest -Request $Request -TenantFilter ([string]$TenantFilter) -ExcludeBodyKeys @('selectedTenants', 'tenantFilter')

            $Gate = Test-CIPPGuardedWriteRequest -Request $ModifiedRequest -IsWrite -DefaultDryRun
            if (-not $Gate.Ok) {
                if ($Gate.StatusCode -eq 400 -or $Gate.StatusCode -eq 429) {
                    $ResponseHeaders = @{}
                    if ($Gate.StatusCode -eq 429) { $ResponseHeaders['Retry-After'] = [string]$Gate.RetryAfter }
                    return [HttpResponseContext]@{
                        StatusCode = $Gate.StatusCode
                        Headers    = $ResponseHeaders
                        Body       = @{ Results = @("Tenant ${TenantFilter}: $($Gate.Message)"); Status = 'Failed' }
                    }
                }
                $Failed++
                "Tenant ${TenantFilter}: $($Gate.Message)"
                continue
            }

            $ConfirmNeeded = $false
            $ConfirmReason = @()
            
            if ($RequestBody.AutoForwardingMode -in @('On', 'Automatic')) {
                $ConfirmNeeded = $true
                $ConfirmReason += 'AutoForwardingMode is On or Automatic (external forwarding enabled)'
            }

            $AcceptedDomains = @()
            try {
                $AcceptedDomainObjs = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AcceptedDomain'
                $AcceptedDomains = @($AcceptedDomainObjs | ForEach-Object { $_.DomainName })
            } catch {
            }

            if ($RequestBody.NotifyOutboundSpamRecipients) {
                foreach ($Recipient in @($RequestBody.NotifyOutboundSpamRecipients)) {
                    $Domain = ([string]$Recipient).Split('@')[1]
                    if ($Domain -notin $AcceptedDomains) {
                        $ConfirmNeeded = $true
                        $ConfirmReason += "External notify recipient: $Recipient"
                    }
                }
            }

            if ($RequestBody.BccSuspiciousOutboundAdditionalRecipients) {
                foreach ($Recipient in @($RequestBody.BccSuspiciousOutboundAdditionalRecipients)) {
                    $Domain = ([string]$Recipient).Split('@')[1]
                    if ($Domain -notin $AcceptedDomains) {
                        $ConfirmNeeded = $true
                        $ConfirmReason += "External BCC recipient: $Recipient"
                    }
                }
            }

            $AllowExternalForwarding = $false
            $AllowExternalForwardingRaw = $ModifiedRequest.Body.allowExternalForwarding
            if ($null -ne $AllowExternalForwardingRaw -and "$AllowExternalForwardingRaw" -ne '') {
                if ("$AllowExternalForwardingRaw" -notin @('true', 'false', '1', '0', 'True', 'False')) {
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result 'allowExternalForwarding must be true or false.'
                    $Failed++
                    "Tenant ${TenantFilter}: allowExternalForwarding must be true or false. AuditId: $AuditId"
                    continue
                }
                $AllowExternalForwarding = "$AllowExternalForwardingRaw" -in @('true', 'True', '1')
            }

            if ($ConfirmNeeded -and -not $AllowExternalForwarding) {
                $Reasons = $ConfirmReason -join '; '
                $Msg = "Explicit confirmation required via allowExternalForwarding flag. Reasons: $Reasons"
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result $Msg
                $Failed++
                "Tenant ${TenantFilter}: $Msg AuditId: $AuditId"
                continue
            }

            if ($Gate.WhatIf) {
                $WhatIfPlan = @(
                    [PSCustomObject]@{ Cmdlet = 'New-HostedOutboundSpamFilterPolicy'; Parameters = @{ Name = $PolicyName } }
                    [PSCustomObject]@{ Cmdlet = 'New-HostedOutboundSpamFilterRule'; Parameters = @{ Name = $PolicyName } }
                )
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -DryRun $true -Result 'DryRun'
                "Tenant ${TenantFilter}: Dry run completed. Would create policy and rule. AuditId: $AuditId"
                continue
            }

            $PolicyParams = @{ Name = $PolicyName }
            if ($RequestBody.AutoForwardingMode) { $PolicyParams.AutoForwardingMode = $RequestBody.AutoForwardingMode }
            if ($null -ne $RequestBody.RecipientLimitExternalPerHour -and "$($RequestBody.RecipientLimitExternalPerHour)" -ne '') {
                $PolicyParams.RecipientLimitExternalPerHour = $RequestBody.RecipientLimitExternalPerHour
            }
            if ($null -ne $RequestBody.RecipientLimitInternalPerHour -and "$($RequestBody.RecipientLimitInternalPerHour)" -ne '') {
                $PolicyParams.RecipientLimitInternalPerHour = $RequestBody.RecipientLimitInternalPerHour
            }
            if ($null -ne $RequestBody.RecipientLimitPerDay -and "$($RequestBody.RecipientLimitPerDay)" -ne '') {
                $PolicyParams.RecipientLimitPerDay = $RequestBody.RecipientLimitPerDay
            }
            if ($RequestBody.ActionWhenThresholdReached) { $PolicyParams.ActionWhenThresholdReached = $RequestBody.ActionWhenThresholdReached }
            if ($null -ne $RequestBody.NotifyOutboundSpam) { $PolicyParams.NotifyOutboundSpam = [bool]$RequestBody.NotifyOutboundSpam }
            if ($RequestBody.NotifyOutboundSpamRecipients) { $PolicyParams.NotifyOutboundSpamRecipients = $RequestBody.NotifyOutboundSpamRecipients }
            if ($null -ne $RequestBody.BccSuspiciousOutboundMail) { $PolicyParams.BccSuspiciousOutboundMail = [bool]$RequestBody.BccSuspiciousOutboundMail }
            if ($RequestBody.BccSuspiciousOutboundAdditionalRecipients) { $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $RequestBody.BccSuspiciousOutboundAdditionalRecipients }

            $CreatedPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-HostedOutboundSpamFilterPolicy' -cmdParams $PolicyParams
            $CreatedPolicyIdentity = $CreatedPolicy.Identity
            $CreatedPolicyGuid = $CreatedPolicy.Guid
            $CreatedPolicyName = $CreatedPolicy.Name

            try {
                $RuleParams = @{
                    Name                           = $PolicyName
                    HostedOutboundSpamFilterPolicy = $CreatedPolicyName
                    Enabled                        = if ($null -ne $RequestBody.Enabled) { [bool]$RequestBody.Enabled } else { $true }
                }
                if ($RequestBody.From) { $RuleParams.From = $RequestBody.From }
                if ($RequestBody.SenderDomainIs) { $RuleParams.SenderDomainIs = $RequestBody.SenderDomainIs }
                if ($RequestBody.FromMemberOf) { $RuleParams.FromMemberOf = $RequestBody.FromMemberOf }
                if ($null -ne $RequestBody.Priority -and "$($RequestBody.Priority)" -ne '') { $RuleParams.Priority = [int]$RequestBody.Priority }
                
                $CreatedRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-HostedOutboundSpamFilterRule' -cmdParams $RuleParams
                $CreatedRuleIdentity = $CreatedRule.Identity
                $CreatedRuleGuid = $CreatedRule.Guid
                $CreatedRuleName = $CreatedRule.Name

                $Rollback = @{
                    Cmdlets = @(
                        @{ Cmdlet = 'Remove-HostedOutboundSpamFilterRule'; Parameters = @{ Identity = $CreatedRuleIdentity; Confirm = $false } }
                        @{ Cmdlet = 'Remove-HostedOutboundSpamFilterPolicy'; Parameters = @{ Identity = $CreatedPolicyIdentity; Confirm = $false } }
                    )
                }

                $After = @{
                    PolicyName = $CreatedPolicyName
                    PolicyGuid = $CreatedPolicyGuid
                    RuleName   = $CreatedRuleName
                    RuleGuid   = $CreatedRuleGuid
                }

                $SuccessMsg = "Successfully created outbound spam filter policy '$CreatedPolicyName' (GUID: $CreatedPolicyGuid) and rule '$CreatedRuleName' (GUID: $CreatedRuleGuid) for $TenantFilter."
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -After $After -DryRun $false -Result 'Success'
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $SuccessMsg -sev Info
                "Tenant ${TenantFilter}: $SuccessMsg AuditId: $AuditId"
            } catch {
                $RuleErrorMessage = Get-CippException -Exception $_
                try {
                    $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Remove-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $CreatedPolicyIdentity; Confirm = $false }
                    $CleanupMsg = "Rule creation failed for $($TenantFilter), successfully removed orphaned policy '$CreatedPolicyName'. Error: $($RuleErrorMessage.NormalizedError)"
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -DryRun $false -Result $CleanupMsg
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $CleanupMsg -sev Error -LogData $RuleErrorMessage
                    $Failed++
                    "Tenant ${TenantFilter}: $CleanupMsg AuditId: $AuditId"
                } catch {
                    $CleanupErrorMessage = Get-CippException -Exception $_
                    $PartialMsg = "Rule creation failed and policy cleanup failed for $($TenantFilter). Policy '$CreatedPolicyName' (GUID: $CreatedPolicyGuid) may be orphaned. Rule error: $($RuleErrorMessage.NormalizedError). Cleanup error: $($CleanupErrorMessage.NormalizedError)"
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -DryRun $false -Result $PartialMsg
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $PartialMsg -sev Error -LogData $CleanupErrorMessage
                    $Failed++
                    "Tenant ${TenantFilter}: $PartialMsg AuditId: $AuditId"
                }
            }
        } catch {
            $Failed++
            $ErrorMessage = Get-CippException -Exception $_
            $FailMsg = "Could not create outbound spam filter policy for $($TenantFilter): $($ErrorMessage.NormalizedError)"
            if ($Gate) {
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -DryRun $false -Result $FailMsg
                $FailMsg = "$FailMsg AuditId: $AuditId"
            }
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $FailMsg -sev Error -LogData $ErrorMessage
            "Tenant ${TenantFilter}: $FailMsg"
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = Get-CippBulkStatusCode -Total @($Tenants).Count -Failed $Failed
            Body       = @{Results = @($Result) }
        })
}
