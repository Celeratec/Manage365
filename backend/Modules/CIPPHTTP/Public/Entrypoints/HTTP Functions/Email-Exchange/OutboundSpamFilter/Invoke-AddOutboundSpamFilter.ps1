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
    $Headers = $Request.Headers

    if (-not (Test-CIPPGuardedTenantWritesEnabled)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Forbidden
            Body       = @{ Results = 'Guarded tenant writes are disabled. Enable the GuardedTenantWrites feature flag.'; Status = 'Failed' }
        }
    }

    $Tenants = ($Request.body.selectedTenants).value

    $AllowedTenants = Test-CippAccess -Request $Request -TenantList
    if ($AllowedTenants -ne 'AllTenants') {
        $AllTenants = Get-Tenants -IncludeErrors
        $AllowedTenantList = $AllTenants | Where-Object { $_.customerId -in $AllowedTenants }
        $Tenants = $Tenants | Where-Object { $_ -in $AllowedTenantList.defaultDomainName }
    }

    if (-not $Request.Body.Name) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'Name is required' }
        })
    }

    $ValidationResult = Test-CIPPOutboundSpamFilterInput -Name $Request.Body.Name `
        -RecipientLimitExternalPerHour $Request.Body.RecipientLimitExternalPerHour `
        -RecipientLimitInternalPerHour $Request.Body.RecipientLimitInternalPerHour `
        -RecipientLimitPerDay $Request.Body.RecipientLimitPerDay `
        -Priority $Request.Body.Priority `
        -From $Request.Body.From `
        -SenderDomainIs $Request.Body.SenderDomainIs `
        -FromMemberOf $Request.Body.FromMemberOf

    if (-not $ValidationResult.Ok) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = $ValidationResult.Message }
        })
    }

    if ($Request.Body.AutoForwardingMode -and $Request.Body.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'AutoForwardingMode must be Automatic, On, or Off' }
        })
    }

    if ($Request.Body.ActionWhenThresholdReached) {
        $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
        if ($Request.Body.ActionWhenThresholdReached -notin $AllowedActions) {
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')" }
            })
        }
    }

    $ScopeCount = 0
    if ($Request.Body.From) { $ScopeCount++ }
    if ($Request.Body.SenderDomainIs) { $ScopeCount++ }
    if ($Request.Body.FromMemberOf) { $ScopeCount++ }

    if ($ScopeCount -eq 0) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'At least one rule scope parameter (From, SenderDomainIs, or FromMemberOf) is required to prevent tenant-wide application' }
        })
    }

    $Failed = 0
    $Result = foreach ($TenantFilter in $tenants) {
        try {
            $ModifiedRequest = @{ Body = @{ tenantFilter = $TenantFilter }; Headers = $Request.Headers }
            if ($Request.Body) {
                if ($Request.Body -is [hashtable] -or $Request.Body -is [System.Collections.IDictionary]) {
                    # The loop tenant is authoritative: a body tenantFilter must not replace it.
                    foreach ($Key in @($Request.Body.Keys)) {
                        if ($Key -notin @('selectedTenants', 'tenantFilter')) { $ModifiedRequest.Body[$Key] = $Request.Body[$Key] }
                    }
                } else {
                    foreach ($Prop in $Request.Body.PSObject.Properties) {
                        if ($Prop.Name -notin @('selectedTenants', 'tenantFilter')) { $ModifiedRequest.Body[$Prop.Name] = $Prop.Value }
                    }
                }
            }
            if ($Request.Query) {
                if ($Request.Query -is [hashtable] -or $Request.Query -is [System.Collections.IDictionary]) {
                    foreach ($Key in @($Request.Query.Keys)) {
                        if (-not $ModifiedRequest.Body.ContainsKey($Key)) { $ModifiedRequest.Body[$Key] = $Request.Query[$Key] }
                    }
                } else {
                    foreach ($Prop in $Request.Query.PSObject.Properties) {
                        if (-not $ModifiedRequest.Body.ContainsKey($Prop.Name)) { $ModifiedRequest.Body[$Prop.Name] = $Prop.Value }
                    }
                }
            }

            $Gate = Test-CIPPGuardedWriteRequest -Request $ModifiedRequest -IsWrite -DefaultDryRun
            if (-not $Gate.Ok) {
                $Failed++
                "Tenant ${TenantFilter}: $($Gate.Message)"
                continue
            }

            $ConfirmNeeded = $false
            $ConfirmReason = @()
            
            if ($Request.Body.AutoForwardingMode -in @('On', 'Automatic')) {
                $ConfirmNeeded = $true
                $ConfirmReason += 'AutoForwardingMode is On or Automatic (external forwarding enabled)'
            }

            $AcceptedDomains = @()
            try {
                $AcceptedDomainObjs = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-AcceptedDomain'
                $AcceptedDomains = @($AcceptedDomainObjs | ForEach-Object { $_.DomainName })
            } catch {
            }

            if ($Request.Body.NotifyOutboundSpamRecipients) {
                foreach ($Recipient in @($Request.Body.NotifyOutboundSpamRecipients)) {
                    $Domain = ([string]$Recipient).Split('@')[1]
                    if ($Domain -notin $AcceptedDomains) {
                        $ConfirmNeeded = $true
                        $ConfirmReason += "External notify recipient: $Recipient"
                    }
                }
            }

            if ($Request.Body.BccSuspiciousOutboundAdditionalRecipients) {
                foreach ($Recipient in @($Request.Body.BccSuspiciousOutboundAdditionalRecipients)) {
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
                    [PSCustomObject]@{ Cmdlet = 'New-HostedOutboundSpamFilterPolicy'; Parameters = @{ Name = $Request.Body.Name } }
                    [PSCustomObject]@{ Cmdlet = 'New-HostedOutboundSpamFilterRule'; Parameters = @{ Name = $Request.Body.Name } }
                )
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $null -DryRun $true -Result 'DryRun'
                "Tenant ${TenantFilter}: Dry run completed. Would create policy and rule. AuditId: $AuditId"
                continue
            }

            $PolicyParams = @{ Name = $Request.Body.Name }
            if ($Request.Body.AutoForwardingMode) { $PolicyParams.AutoForwardingMode = $Request.Body.AutoForwardingMode }
            if ($null -ne $Request.Body.RecipientLimitExternalPerHour) { $PolicyParams.RecipientLimitExternalPerHour = $Request.Body.RecipientLimitExternalPerHour }
            if ($null -ne $Request.Body.RecipientLimitInternalPerHour) { $PolicyParams.RecipientLimitInternalPerHour = $Request.Body.RecipientLimitInternalPerHour }
            if ($null -ne $Request.Body.RecipientLimitPerDay) { $PolicyParams.RecipientLimitPerDay = $Request.Body.RecipientLimitPerDay }
            if ($Request.Body.ActionWhenThresholdReached) { $PolicyParams.ActionWhenThresholdReached = $Request.Body.ActionWhenThresholdReached }
            if ($null -ne $Request.Body.NotifyOutboundSpam) { $PolicyParams.NotifyOutboundSpam = [bool]$Request.Body.NotifyOutboundSpam }
            if ($Request.Body.NotifyOutboundSpamRecipients) { $PolicyParams.NotifyOutboundSpamRecipients = $Request.Body.NotifyOutboundSpamRecipients }
            if ($null -ne $Request.Body.BccSuspiciousOutboundMail) { $PolicyParams.BccSuspiciousOutboundMail = [bool]$Request.Body.BccSuspiciousOutboundMail }
            if ($Request.Body.BccSuspiciousOutboundAdditionalRecipients) { $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $Request.Body.BccSuspiciousOutboundAdditionalRecipients }

            $CreatedPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-HostedOutboundSpamFilterPolicy' -cmdParams $PolicyParams
            $CreatedPolicyIdentity = $CreatedPolicy.Identity
            $CreatedPolicyGuid = $CreatedPolicy.Guid
            $CreatedPolicyName = $CreatedPolicy.Name

            try {
                $RuleParams = @{
                    Name = $Request.Body.Name
                    HostedOutboundSpamFilterPolicy = $CreatedPolicyName
                    Enabled = if ($null -ne $Request.Body.Enabled) { [bool]$Request.Body.Enabled } else { $true }
                }
                if ($Request.Body.From) { $RuleParams.From = $Request.Body.From }
                if ($Request.Body.SenderDomainIs) { $RuleParams.SenderDomainIs = $Request.Body.SenderDomainIs }
                if ($Request.Body.FromMemberOf) { $RuleParams.FromMemberOf = $Request.Body.FromMemberOf }
                if ($null -ne $Request.Body.Priority) { $RuleParams.Priority = [int]$Request.Body.Priority }
                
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
                    RuleName = $CreatedRuleName
                    RuleGuid = $CreatedRuleGuid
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
