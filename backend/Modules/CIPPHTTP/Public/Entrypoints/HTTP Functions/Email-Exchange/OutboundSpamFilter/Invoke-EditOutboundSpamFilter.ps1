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
    $Body = ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Request.Body
    $Query = ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Request.Query
    $TenantFilter = $Query['tenantFilter']
    if ($null -eq $TenantFilter -or "$TenantFilter" -eq '') { $TenantFilter = $Body['tenantFilter'] }
    $PolicyIdentity = $Query['policyIdentity']
    if ($null -eq $PolicyIdentity -or "$PolicyIdentity" -eq '') { $PolicyIdentity = $Body['policyIdentity'] }
    $RuleIdentity = $Query['ruleIdentity']
    if ($null -eq $RuleIdentity -or "$RuleIdentity" -eq '') { $RuleIdentity = $Body['ruleIdentity'] }

    if (-not (Test-CIPPGuardedTenantWritesEnabled)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::Forbidden
            Body       = @{ Results = 'Guarded tenant writes are disabled. Enable the GuardedTenantWrites feature flag.'; Status = 'Failed' }
        }
    }

    $ModifiedRequest = New-CIPPOutboundSpamFilterGuardedRequest -Request @{ Body = $Body; Query = $Query; Headers = $Request.Headers } -TenantFilter $TenantFilter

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
        -RecipientLimitExternalPerHour $Body.RecipientLimitExternalPerHour `
        -RecipientLimitInternalPerHour $Body.RecipientLimitInternalPerHour `
        -RecipientLimitPerDay $Body.RecipientLimitPerDay `
        -Priority $Body.Priority `
        -From $Body.From `
        -SenderDomainIs $Body.SenderDomainIs `
        -FromMemberOf $Body.FromMemberOf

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

    $AllowDefaultRaw = Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue $Query.allowDefault -BodyValue $Body.allowDefault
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

            if ($Body.AutoForwardingMode) {
                if ($Body.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
                    $Msg = 'AutoForwardingMode must be Automatic, On, or Off'
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.AutoForwardingMode = $Body.AutoForwardingMode
            }

            if ($Body.ActionWhenThresholdReached) {
                $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
                if ($Body.ActionWhenThresholdReached -notin $AllowedActions) {
                    $Msg = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')"
                    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = $Msg; AuditId = $AuditId }
                    })
                }
                $PolicyParams.ActionWhenThresholdReached = $Body.ActionWhenThresholdReached
            }

            if ($null -ne $Body.RecipientLimitExternalPerHour) { $PolicyParams.RecipientLimitExternalPerHour = [int]$Body.RecipientLimitExternalPerHour }
            if ($null -ne $Body.RecipientLimitInternalPerHour) { $PolicyParams.RecipientLimitInternalPerHour = [int]$Body.RecipientLimitInternalPerHour }
            if ($null -ne $Body.RecipientLimitPerDay) { $PolicyParams.RecipientLimitPerDay = [int]$Body.RecipientLimitPerDay }
            if ($null -ne $Body.NotifyOutboundSpam) { $PolicyParams.NotifyOutboundSpam = [bool]$Body.NotifyOutboundSpam }
            if ($Body.NotifyOutboundSpamRecipients) { $PolicyParams.NotifyOutboundSpamRecipients = $Body.NotifyOutboundSpamRecipients }
            if ($null -ne $Body.BccSuspiciousOutboundMail) { $PolicyParams.BccSuspiciousOutboundMail = [bool]$Body.BccSuspiciousOutboundMail }
            if ($Body.BccSuspiciousOutboundAdditionalRecipients) { $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $Body.BccSuspiciousOutboundAdditionalRecipients }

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

            if ($Body.From) { $RuleParams.From = $Body.From }
            if ($Body.SenderDomainIs) { $RuleParams.SenderDomainIs = $Body.SenderDomainIs }
            if ($Body.FromMemberOf) { $RuleParams.FromMemberOf = $Body.FromMemberOf }
            if ($null -ne $Body.Priority) { $RuleParams.Priority = [int]$Body.Priority }
            if ($null -ne $Body.Enabled) { $RuleParams.Enabled = [bool]$Body.Enabled }

            if ($RuleParams.Count -gt 0 -and ($Body.From -or $Body.SenderDomainIs -or $Body.FromMemberOf)) {
                $RulePolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
                if ($RulePolicyName) {
                    try {
                        $RulePolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $RulePolicyName }
                        if ($RulePolicy.AutoForwardingMode -in @('On', 'Automatic')) {
                            $OldFrom = @($ExistingRule.From | Where-Object { $_ })
                            $OldSenderDomainIs = @($ExistingRule.SenderDomainIs | Where-Object { $_ })
                            $OldFromMemberOf = @($ExistingRule.FromMemberOf | Where-Object { $_ })
                            
                            $NewFrom = if ($Body.From) { @($Body.From | Where-Object { $_ }) } else { $OldFrom }
                            $NewSenderDomainIs = if ($Body.SenderDomainIs) { @($Body.SenderDomainIs | Where-Object { $_ }) } else { $OldSenderDomainIs }
                            $NewFromMemberOf = if ($Body.FromMemberOf) { @($Body.FromMemberOf | Where-Object { $_ }) } else { $OldFromMemberOf }
                            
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
                                $AllowScopeWideningRaw = Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue $Query.allowExternalForwarding -BodyValue $Body.allowExternalForwarding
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
