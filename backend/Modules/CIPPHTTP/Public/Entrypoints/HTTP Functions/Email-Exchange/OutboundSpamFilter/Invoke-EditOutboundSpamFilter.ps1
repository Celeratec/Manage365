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
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $PolicyIdentity = $Request.Query.policyIdentity ?? $Request.Body.policyIdentity
    $RuleIdentity = $Request.Query.ruleIdentity ?? $Request.Body.ruleIdentity

    if (-not (Test-CIPPGuardedTenantWritesEnabled)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Forbidden
            Body       = @{ Results = 'Guarded tenant writes are disabled. Enable the GuardedTenantWrites feature flag.'; Status = 'Failed' }
        }
    }

    $ModifiedRequest = @{ Body = @{ tenantFilter = $TenantFilter }; Headers = $Request.Headers }
    if ($Request.Body) {
        if ($Request.Body -is [hashtable] -or $Request.Body -is [System.Collections.IDictionary]) {
            # tenantFilter is resolved once above; a body value must not replace it, or the gate
            # would authorise one tenant while the Exchange calls run against another.
            foreach ($Key in @($Request.Body.Keys)) { if ($Key -ne 'tenantFilter') { $ModifiedRequest.Body[$Key] = $Request.Body[$Key] } }
        } else {
            foreach ($Prop in $Request.Body.PSObject.Properties) { if ($Prop.Name -ne 'tenantFilter') { $ModifiedRequest.Body[$Prop.Name] = $Prop.Value } }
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
        -RecipientLimitExternalPerHour $Request.Body.RecipientLimitExternalPerHour `
        -RecipientLimitInternalPerHour $Request.Body.RecipientLimitInternalPerHour `
        -RecipientLimitPerDay $Request.Body.RecipientLimitPerDay `
        -Priority $Request.Body.Priority `
        -From $Request.Body.From `
        -SenderDomainIs $Request.Body.SenderDomainIs `
        -FromMemberOf $Request.Body.FromMemberOf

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

    $AllowDefaultRaw = $Request.Query.allowDefault ?? $Request.Body.allowDefault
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

            if ($Request.Body.AutoForwardingMode) {
                if ($Request.Body.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
                    $Msg = 'AutoForwardingMode must be Automatic, On, or Off'
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.AutoForwardingMode = $Request.Body.AutoForwardingMode
            }

            if ($Request.Body.ActionWhenThresholdReached) {
                $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
                if ($Request.Body.ActionWhenThresholdReached -notin $AllowedActions) {
                    $Msg = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')"
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.ActionWhenThresholdReached = $Request.Body.ActionWhenThresholdReached
            }

            if ($null -ne $Request.Body.RecipientLimitExternalPerHour) { $PolicyParams.RecipientLimitExternalPerHour = $Request.Body.RecipientLimitExternalPerHour }
            if ($null -ne $Request.Body.RecipientLimitInternalPerHour) { $PolicyParams.RecipientLimitInternalPerHour = $Request.Body.RecipientLimitInternalPerHour }
            if ($null -ne $Request.Body.RecipientLimitPerDay) { $PolicyParams.RecipientLimitPerDay = $Request.Body.RecipientLimitPerDay }
            if ($null -ne $Request.Body.NotifyOutboundSpam) { $PolicyParams.NotifyOutboundSpam = [bool]$Request.Body.NotifyOutboundSpam }
            if ($Request.Body.NotifyOutboundSpamRecipients) { $PolicyParams.NotifyOutboundSpamRecipients = $Request.Body.NotifyOutboundSpamRecipients }
            if ($null -ne $Request.Body.BccSuspiciousOutboundMail) { $PolicyParams.BccSuspiciousOutboundMail = [bool]$Request.Body.BccSuspiciousOutboundMail }
            if ($Request.Body.BccSuspiciousOutboundAdditionalRecipients) { $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $Request.Body.BccSuspiciousOutboundAdditionalRecipients }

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

            if ($Request.Body.From) { $RuleParams.From = $Request.Body.From }
            if ($Request.Body.SenderDomainIs) { $RuleParams.SenderDomainIs = $Request.Body.SenderDomainIs }
            if ($Request.Body.FromMemberOf) { $RuleParams.FromMemberOf = $Request.Body.FromMemberOf }
            if ($null -ne $Request.Body.Priority) { $RuleParams.Priority = [int]$Request.Body.Priority }
            if ($null -ne $Request.Body.Enabled) { $RuleParams.Enabled = [bool]$Request.Body.Enabled }

            if ($RuleParams.Count -gt 0 -and ($Request.Body.From -or $Request.Body.SenderDomainIs -or $Request.Body.FromMemberOf)) {
                $RulePolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
                if ($RulePolicyName) {
                    try {
                        $RulePolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $RulePolicyName }
                        if ($RulePolicy.AutoForwardingMode -in @('On', 'Automatic')) {
                            $OldFrom = @($ExistingRule.From | Where-Object { $_ })
                            $OldSenderDomainIs = @($ExistingRule.SenderDomainIs | Where-Object { $_ })
                            $OldFromMemberOf = @($ExistingRule.FromMemberOf | Where-Object { $_ })
                            
                            $NewFrom = if ($Request.Body.From) { @($Request.Body.From | Where-Object { $_ }) } else { $OldFrom }
                            $NewSenderDomainIs = if ($Request.Body.SenderDomainIs) { @($Request.Body.SenderDomainIs | Where-Object { $_ }) } else { $OldSenderDomainIs }
                            $NewFromMemberOf = if ($Request.Body.FromMemberOf) { @($Request.Body.FromMemberOf | Where-Object { $_ }) } else { $OldFromMemberOf }
                            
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
                                $AllowScopeWideningRaw = $Request.Query.allowExternalForwarding ?? $Request.Body.allowExternalForwarding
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
