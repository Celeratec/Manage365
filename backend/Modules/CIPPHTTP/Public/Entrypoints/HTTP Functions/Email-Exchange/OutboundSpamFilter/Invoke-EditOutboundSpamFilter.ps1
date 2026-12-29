Function Invoke-EditOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Edits a hosted outbound spam filter policy and/or its associated rule with Default policy protection, ticket gate, and audit.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    # Query wins over Body for tenant/identity (same as `Query ?? Body`); body tenantFilter
    # must not become the gated tenant while Exchange still uses the query tenant.
    $TenantFilter = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('tenantFilter', 'TenantFilter') -QueryOnly
    if ([string]::IsNullOrWhiteSpace($TenantFilter)) {
        $TenantFilter = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('tenantFilter', 'TenantFilter') -BodyOnly
    }
    $PolicyIdentity = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('policyIdentity', 'PolicyIdentity') -QueryOnly
    if ([string]::IsNullOrWhiteSpace($PolicyIdentity)) {
        $PolicyIdentity = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('policyIdentity', 'PolicyIdentity') -BodyOnly
    }
    $RuleIdentity = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('ruleIdentity', 'RuleIdentity') -QueryOnly
    if ([string]::IsNullOrWhiteSpace($RuleIdentity)) {
        $RuleIdentity = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('ruleIdentity', 'RuleIdentity') -BodyOnly
    }

    if (-not (Test-CIPPGuardedTenantWritesEnabled)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Forbidden
            Body       = @{ Results = 'Guarded tenant writes are disabled. Enable the GuardedTenantWrites feature flag.'; Status = 'Failed' }
        }
    }

    # tenantFilter is resolved once above; a body value must not replace it, or the gate
    # would authorise one tenant while the Exchange calls run against another.
    $ModifiedRequest = New-CIPPGuardedWriteModifiedRequest -Request $Request -TenantFilter ([string]$TenantFilter) -ExcludeBodyKeys @('tenantFilter')

    $Gate = Test-CIPPGuardedWriteRequest -Request $ModifiedRequest -IsWrite -DefaultDryRun
    if (-not $Gate.Ok) {
        $Headers = @{}
        if ($Gate.StatusCode -eq 429) { $Headers['Retry-After'] = [string]$Gate.RetryAfter }
        return [HttpResponseContext]@{ StatusCode = $Gate.StatusCode; Headers = $Headers; Body = @{ Results = $Gate.Message; Status = 'Failed' } }
    }

    if (-not $PolicyIdentity -and -not $RuleIdentity) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result 'Either policyIdentity or ruleIdentity is required'
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'Either policyIdentity or ruleIdentity is required'; AuditId = $AuditId }
        })
    }

    $ValidationResult = Test-CIPPOutboundSpamFilterInput -Identity $PolicyIdentity `
        -RecipientLimitExternalPerHour $ModifiedRequest.Body.RecipientLimitExternalPerHour `
        -RecipientLimitInternalPerHour $ModifiedRequest.Body.RecipientLimitInternalPerHour `
        -RecipientLimitPerDay $ModifiedRequest.Body.RecipientLimitPerDay `
        -Priority $ModifiedRequest.Body.Priority `
        -From $ModifiedRequest.Body.From `
        -SenderDomainIs $ModifiedRequest.Body.SenderDomainIs `
        -FromMemberOf $ModifiedRequest.Body.FromMemberOf

    if (-not $ValidationResult.Ok) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result $ValidationResult.Message
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = $ValidationResult.Message; AuditId = $AuditId }
        })
    }

    $PolicyParams = @{}
    $RuleParams = @{}
    $WhatIfPlan = @()
    $Before = @{}
    $ResolvedPolicyIdentity = $null
    $ResolvedRuleIdentity = $null

    $AllowDefaultRaw = $ModifiedRequest.Body.allowDefault
    $AllowDefault = $false
    if ($null -ne $AllowDefaultRaw -and "$AllowDefaultRaw" -ne '') {
        if ("$AllowDefaultRaw" -notin @('true', 'false', '1', '0', 'True', 'False')) {
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result 'allowDefault must be true or false.'
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{Results = 'allowDefault must be true or false.'; AuditId = $AuditId }
            })
        }
        $AllowDefault = "$AllowDefaultRaw" -in @('true', 'True', '1')
    }

    if ($PolicyIdentity) {
        try {
            $ExistingPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyIdentity }
            $ResolvedPolicyIdentity = $ExistingPolicy.Identity
            $Before.Policy = $ExistingPolicy
            
            if (($ExistingPolicy.Identity -eq 'Default' -or $ExistingPolicy.IsDefault -eq $true) -and -not $AllowDefault) {
                $Msg = 'Editing the Default outbound spam filter policy requires explicit confirmation via allowDefault parameter'
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{Results = $Msg; AuditId = $AuditId }
                })
            }

            if ($ModifiedRequest.Body.AutoForwardingMode) {
                if ($ModifiedRequest.Body.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
                    $Msg = 'AutoForwardingMode must be Automatic, On, or Off'
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.AutoForwardingMode = $ModifiedRequest.Body.AutoForwardingMode
            }

            if ($ModifiedRequest.Body.ActionWhenThresholdReached) {
                $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
                if ($ModifiedRequest.Body.ActionWhenThresholdReached -notin $AllowedActions) {
                    $Msg = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')"
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.ActionWhenThresholdReached = $ModifiedRequest.Body.ActionWhenThresholdReached
            }

            if ($null -ne $ModifiedRequest.Body.RecipientLimitExternalPerHour) { $PolicyParams.RecipientLimitExternalPerHour = $ModifiedRequest.Body.RecipientLimitExternalPerHour }
            if ($null -ne $ModifiedRequest.Body.RecipientLimitInternalPerHour) { $PolicyParams.RecipientLimitInternalPerHour = $ModifiedRequest.Body.RecipientLimitInternalPerHour }
            if ($null -ne $ModifiedRequest.Body.RecipientLimitPerDay) { $PolicyParams.RecipientLimitPerDay = $ModifiedRequest.Body.RecipientLimitPerDay }
            if ($null -ne $ModifiedRequest.Body.NotifyOutboundSpam) { $PolicyParams.NotifyOutboundSpam = [bool]$ModifiedRequest.Body.NotifyOutboundSpam }
            if ($ModifiedRequest.Body.NotifyOutboundSpamRecipients) { $PolicyParams.NotifyOutboundSpamRecipients = $ModifiedRequest.Body.NotifyOutboundSpamRecipients }
            if ($null -ne $ModifiedRequest.Body.BccSuspiciousOutboundMail) { $PolicyParams.BccSuspiciousOutboundMail = [bool]$ModifiedRequest.Body.BccSuspiciousOutboundMail }
            if ($ModifiedRequest.Body.BccSuspiciousOutboundAdditionalRecipients) { $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $ModifiedRequest.Body.BccSuspiciousOutboundAdditionalRecipients }

            if ($PolicyParams.Count -gt 0) {
                $PolicyParams.Identity = $ResolvedPolicyIdentity
                $WhatIfPlan += [PSCustomObject]@{
                    Cmdlet = 'Set-HostedOutboundSpamFilterPolicy'
                    Parameters = $PolicyParams
                }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Msg = "Failed to read existing policy: $($ErrorMessage.NormalizedError)"
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result $Msg
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = $Msg; AuditId = $AuditId }
            })
        }
    }

    if ($RuleIdentity) {
        try {
            $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
            $ResolvedRuleIdentity = $ExistingRule.Identity
            $Before.Rule = $ExistingRule

            $RulePolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
            if ($RulePolicyName -and -not $PolicyIdentity) {
                try {
                    $RulePolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $RulePolicyName }
                    $Before.RulePolicy = $RulePolicy
                    if (($RulePolicy.Identity -eq 'Default' -or $RulePolicy.IsDefault -eq $true) -and -not $AllowDefault) {
                        $Msg = 'Editing rules associated with the Default outbound spam filter policy requires explicit confirmation via allowDefault parameter'
                        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                        return ([HttpResponseContext]@{
                            StatusCode = [HttpStatusCode]::Forbidden
                            Body       = @{Results = $Msg; AuditId = $AuditId }
                        })
                    }
                } catch {
                }
            }

            if ($ModifiedRequest.Body.From) { $RuleParams.From = $ModifiedRequest.Body.From }
            if ($ModifiedRequest.Body.SenderDomainIs) { $RuleParams.SenderDomainIs = $ModifiedRequest.Body.SenderDomainIs }
            if ($ModifiedRequest.Body.FromMemberOf) { $RuleParams.FromMemberOf = $ModifiedRequest.Body.FromMemberOf }
            if ($null -ne $ModifiedRequest.Body.Priority) { $RuleParams.Priority = [int]$ModifiedRequest.Body.Priority }
            if ($null -ne $ModifiedRequest.Body.Enabled) { $RuleParams.Enabled = [bool]$ModifiedRequest.Body.Enabled }

            if ($RuleParams.Count -gt 0 -and ($ModifiedRequest.Body.From -or $ModifiedRequest.Body.SenderDomainIs -or $ModifiedRequest.Body.FromMemberOf)) {
                $RulePolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
                if ($RulePolicyName) {
                    try {
                        $RulePolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $RulePolicyName }
                        if ($RulePolicy.AutoForwardingMode -in @('On', 'Automatic')) {
                            $OldFrom = @($ExistingRule.From | Where-Object { $_ })
                            $OldSenderDomainIs = @($ExistingRule.SenderDomainIs | Where-Object { $_ })
                            $OldFromMemberOf = @($ExistingRule.FromMemberOf | Where-Object { $_ })
                            
                            $NewFrom = if ($ModifiedRequest.Body.From) { @($ModifiedRequest.Body.From | Where-Object { $_ }) } else { $OldFrom }
                            $NewSenderDomainIs = if ($ModifiedRequest.Body.SenderDomainIs) { @($ModifiedRequest.Body.SenderDomainIs | Where-Object { $_ }) } else { $OldSenderDomainIs }
                            $NewFromMemberOf = if ($ModifiedRequest.Body.FromMemberOf) { @($ModifiedRequest.Body.FromMemberOf | Where-Object { $_ }) } else { $OldFromMemberOf }
                            
                            $ScopeWidened = $false
                            foreach ($Item in $NewFrom) {
                                if ($Item -notin $OldFrom) { $ScopeWidened = $true; break }
                            }
                            if (-not $ScopeWidened) {
                                foreach ($Item in $NewSenderDomainIs) {
                                    if ($Item -notin $OldSenderDomainIs) { $ScopeWidened = $true; break }
                                }
                            }
                            if (-not $ScopeWidened) {
                                foreach ($Item in $NewFromMemberOf) {
                                    if ($Item -notin $OldFromMemberOf) { $ScopeWidened = $true; break }
                                }
                            }
                            
                            if ($ScopeWidened) {
                                $AllowScopeWideningRaw = $ModifiedRequest.Body.allowExternalForwarding
                                $AllowScopeWidening = $false
                                if ($null -ne $AllowScopeWideningRaw -and "$AllowScopeWideningRaw" -ne '') {
                                    if ("$AllowScopeWideningRaw" -notin @('true', 'false', '1', '0', 'True', 'False')) {
                                        $Msg = 'allowExternalForwarding must be true or false.'
                                        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                                        return ([HttpResponseContext]@{
                                            StatusCode = [HttpStatusCode]::BadRequest
                                            Body       = @{Results = $Msg; AuditId = $AuditId }
                                        })
                                    }
                                    $AllowScopeWidening = "$AllowScopeWideningRaw" -in @('true', 'True', '1')
                                }
                                
                                if (-not $AllowScopeWidening) {
                                    $Msg = "Widening rule scope on a policy with AutoForwardingMode $($RulePolicy.AutoForwardingMode) requires explicit confirmation via allowExternalForwarding flag"
                                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                                    return ([HttpResponseContext]@{
                                        StatusCode = [HttpStatusCode]::Forbidden
                                        Body       = @{Results = $Msg; AuditId = $AuditId }
                                    })
                                }
                            }
                        }
                    } catch {
                    }
                }
            }

            if ($RuleParams.Count -gt 0) {
                $RuleParams.Identity = $ResolvedRuleIdentity
                $WhatIfPlan += [PSCustomObject]@{
                    Cmdlet = 'Set-HostedOutboundSpamFilterRule'
                    Parameters = $RuleParams
                }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            $Msg = "Failed to read existing rule: $($ErrorMessage.NormalizedError)"
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result $Msg
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = $Msg; AuditId = $AuditId }
            })
        }
    }

    if ($PolicyParams.Count -eq 0 -and $RuleParams.Count -eq 0) {
        $Msg = 'No valid parameters provided for update'
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = $Msg; AuditId = $AuditId }
        })
    }

    if ($Gate.WhatIf) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $true -Result 'DryRun'
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @{
                Results = 'Dry run completed - no changes made'
                WhatIfPlan = $WhatIfPlan
                DryRun = $true
                Before = $Before
                AuditId = $AuditId
                ticketNumber = $Gate.Ticket
            }
        })
    }

    try {
        $Results = @()
        $After = @{}
        
        if ($PolicyParams.Count -gt 0) {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-HostedOutboundSpamFilterPolicy' -cmdParams $PolicyParams -useSystemMailbox $true
            $Results += "Updated outbound spam filter policy $ResolvedPolicyIdentity"
            $After.Policy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $ResolvedPolicyIdentity }
        }

        if ($RuleParams.Count -gt 0) {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-HostedOutboundSpamFilterRule' -cmdParams $RuleParams -useSystemMailbox $true
            $Results += "Updated outbound spam filter rule $ResolvedRuleIdentity"
            $After.Rule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $ResolvedRuleIdentity }
        }

        $Result = $Results -join '; '
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -After $After -DryRun $false -Result 'Success'
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update outbound spam filter: $($ErrorMessage.NormalizedError)"
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $false -Result $Result
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @(); AuditId = $AuditId; Before = $Before; After = $After; ticketNumber = $Gate.Ticket; dryRun = $false }
        })
}
