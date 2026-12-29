Function Invoke-RemoveOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Removes a hosted outbound spam filter rule and policy with Default policy protection, ticket gate, and audit. Removes rule first, then policy.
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

    $WhatIfPlan = @()
    $Before = @{}

    if ($PolicyIdentity) {
        try {
            $ExistingPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyIdentity }
            $Before.Policy = $ExistingPolicy
            
            if ($ExistingPolicy.Identity -eq 'Default' -or $ExistingPolicy.IsDefault -eq $true) {
                $Msg = 'The Default outbound spam filter policy cannot be removed'
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{Results = $Msg; AuditId = $AuditId }
                })
            }

            if ($RuleIdentity) {
                try {
                    $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
                    $Before.Rule = $ExistingRule
                    $WhatIfPlan += [PSCustomObject]@{
                        Cmdlet = 'Remove-HostedOutboundSpamFilterRule'
                        Parameters = @{ Identity = $ExistingRule.Identity; Confirm = $false }
                    }
                } catch {
                    $WhatIfPlan += [PSCustomObject]@{
                        Note = "Rule $RuleIdentity not found or already removed"
                    }
                }
            } else {
                try {
                    $AssociatedRules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' | Where-Object { $_.HostedOutboundSpamFilterPolicy -eq $ExistingPolicy.Name }
                    $Before.AssociatedRules = $AssociatedRules
                    foreach ($Rule in $AssociatedRules) {
                        $WhatIfPlan += [PSCustomObject]@{
                            Cmdlet = 'Remove-HostedOutboundSpamFilterRule'
                            Parameters = @{ Identity = $Rule.Identity; Confirm = $false }
                        }
                    }
                } catch {
                    $WhatIfPlan += [PSCustomObject]@{
                        Note = 'No associated rules found'
                    }
                }
            }

            $WhatIfPlan += [PSCustomObject]@{
                Cmdlet = 'Remove-HostedOutboundSpamFilterPolicy'
                Parameters = @{ Identity = $ExistingPolicy.Identity; Confirm = $false }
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
    } elseif ($RuleIdentity) {
        try {
            $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
            $Before.Rule = $ExistingRule
            
            $RulePolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
            if ($RulePolicyName) {
                try {
                    $RulePolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $RulePolicyName }
                    $Before.RulePolicy = $RulePolicy
                } catch {
                }
            }
            
            $WhatIfPlan += [PSCustomObject]@{
                Cmdlet = 'Remove-HostedOutboundSpamFilterRule'
                Parameters = @{ Identity = $ExistingRule.Identity; Confirm = $false }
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
        
        foreach ($Step in $WhatIfPlan) {
            if ($Step.Cmdlet) {
                $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Step.Cmdlet -cmdParams $Step.Parameters -useSystemMailbox $true
                $Results += "Executed $($Step.Cmdlet) with Identity $($Step.Parameters.Identity)"
            }
        }

        $Result = $Results -join '; '
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -After $null -DryRun $false -Result 'Success'
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to remove outbound spam filter: $($ErrorMessage.NormalizedError)"
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $false -Result $Result
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @(); AuditId = $AuditId; Before = $Before; ticketNumber = $Gate.Ticket; dryRun = $false }
        })
}
