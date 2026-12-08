Function Invoke-EditOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Edits a hosted outbound spam filter policy and/or its associated rule with Default policy protection.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $PolicyIdentity = $Request.Query.policyIdentity ?? $Request.Body.policyIdentity
    $RuleIdentity = $Request.Query.ruleIdentity ?? $Request.Body.ruleIdentity
    $AllowDefault = [bool]($Request.Query.allowDefault -eq 'true' -or $Request.Body.allowDefault -eq $true)
    $DryRun = [bool]($Request.Query.dryRun -eq 'true' -or $Request.Body.dryRun -eq $true)

    if (-not $PolicyIdentity -and -not $RuleIdentity) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'Either policyIdentity or ruleIdentity is required' }
        })
    }

    $PolicyParams = @{}
    $RuleParams = @{}
    $WhatIfPlan = @()

    if ($PolicyIdentity) {
        try {
            $ExistingPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyIdentity }
            
            if (($ExistingPolicy.Identity -eq 'Default' -or $ExistingPolicy.IsDefault -eq $true) -and -not $AllowDefault) {
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{Results = 'Editing the Default outbound spam filter policy requires explicit confirmation via allowDefault parameter' }
                })
            }

            if ($Request.Body.AutoForwardingMode) {
                if ($Request.Body.AutoForwardingMode -notin @('Automatic', 'On', 'Off')) {
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = 'AutoForwardingMode must be Automatic, On, or Off' }
                    })
                }
                $PolicyParams.AutoForwardingMode = $Request.Body.AutoForwardingMode
            }

            if ($null -ne $Request.Body.RecipientLimitExternalPerHour) { 
                $PolicyParams.RecipientLimitExternalPerHour = $Request.Body.RecipientLimitExternalPerHour 
            }
            if ($null -ne $Request.Body.RecipientLimitInternalPerHour) { 
                $PolicyParams.RecipientLimitInternalPerHour = $Request.Body.RecipientLimitInternalPerHour 
            }
            if ($null -ne $Request.Body.RecipientLimitPerDay) { 
                $PolicyParams.RecipientLimitPerDay = $Request.Body.RecipientLimitPerDay 
            }

            if ($Request.Body.ActionWhenThresholdReached) {
                $AllowedActions = @('Alert', 'BlockUser', 'BlockUserForToday')
                if ($Request.Body.ActionWhenThresholdReached -notin $AllowedActions) {
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::BadRequest
                        Body       = @{Results = "ActionWhenThresholdReached must be one of: $($AllowedActions -join ', ')" }
                    })
                }
                $PolicyParams.ActionWhenThresholdReached = $Request.Body.ActionWhenThresholdReached
            }

            if ($null -ne $Request.Body.NotifyOutboundSpam) { 
                $PolicyParams.NotifyOutboundSpam = [bool]$Request.Body.NotifyOutboundSpam 
            }
            if ($Request.Body.NotifyOutboundSpamRecipients) { 
                $PolicyParams.NotifyOutboundSpamRecipients = $Request.Body.NotifyOutboundSpamRecipients 
            }
            if ($null -ne $Request.Body.BccSuspiciousOutboundMail) { 
                $PolicyParams.BccSuspiciousOutboundMail = [bool]$Request.Body.BccSuspiciousOutboundMail 
            }
            if ($Request.Body.BccSuspiciousOutboundAdditionalRecipients) { 
                $PolicyParams.BccSuspiciousOutboundAdditionalRecipients = $Request.Body.BccSuspiciousOutboundAdditionalRecipients 
            }

            if ($PolicyParams.Count -gt 0) {
                $PolicyParams.Identity = $PolicyIdentity
                $WhatIfPlan += [PSCustomObject]@{
                    Cmdlet = 'Set-HostedOutboundSpamFilterPolicy'
                    Parameters = $PolicyParams
                }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = "Failed to read existing policy: $($ErrorMessage.NormalizedError)" }
            })
        }
    }

    if ($RuleIdentity) {
        try {
            $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }

            if ($Request.Body.From) { $RuleParams.From = $Request.Body.From }
            if ($Request.Body.SenderDomainIs) { $RuleParams.SenderDomainIs = $Request.Body.SenderDomainIs }
            if ($Request.Body.FromMemberOf) { $RuleParams.FromMemberOf = $Request.Body.FromMemberOf }
            if ($null -ne $Request.Body.Priority) { $RuleParams.Priority = [int]$Request.Body.Priority }
            if ($null -ne $Request.Body.Enabled) { $RuleParams.Enabled = [bool]$Request.Body.Enabled }

            if ($RuleParams.Count -gt 0) {
                $RuleParams.Identity = $RuleIdentity
                $WhatIfPlan += [PSCustomObject]@{
                    Cmdlet = 'Set-HostedOutboundSpamFilterRule'
                    Parameters = $RuleParams
                }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = "Failed to read existing rule: $($ErrorMessage.NormalizedError)" }
            })
        }
    }

    if ($PolicyParams.Count -eq 0 -and $RuleParams.Count -eq 0) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'No valid parameters provided for update' }
        })
    }

    if ($DryRun) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @{
                Results = 'Dry run completed - no changes made'
                WhatIfPlan = $WhatIfPlan
                DryRun = $true
            }
        })
    }

    try {
        $Results = @()
        
        if ($PolicyParams.Count -gt 0) {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-HostedOutboundSpamFilterPolicy' -cmdParams $PolicyParams -useSystemMailbox $true
            $Results += "Updated outbound spam filter policy $PolicyIdentity"
        }

        if ($RuleParams.Count -gt 0) {
            $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Set-HostedOutboundSpamFilterRule' -cmdParams $RuleParams -useSystemMailbox $true
            $Results += "Updated outbound spam filter rule $RuleIdentity"
        }

        $Result = $Results -join '; '
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update outbound spam filter: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @() }
        })
}
