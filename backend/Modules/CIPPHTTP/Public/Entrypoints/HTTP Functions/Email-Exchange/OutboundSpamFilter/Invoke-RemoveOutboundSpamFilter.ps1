Function Invoke-RemoveOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Removes a hosted outbound spam filter rule and policy with Default policy protection. Removes rule first, then policy.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $PolicyIdentity = $Request.Query.policyIdentity ?? $Request.Body.policyIdentity
    $RuleIdentity = $Request.Query.ruleIdentity ?? $Request.Body.ruleIdentity
    $DryRun = [bool]($Request.Query.dryRun -eq 'true' -or $Request.Body.dryRun -eq $true)

    if (-not $PolicyIdentity -and -not $RuleIdentity) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'Either policyIdentity or ruleIdentity is required' }
        })
    }

    $WhatIfPlan = @()

    if ($PolicyIdentity) {
        try {
            $ExistingPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyIdentity }
            
            if ($ExistingPolicy.Identity -eq 'Default' -or $ExistingPolicy.IsDefault -eq $true) {
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{Results = 'The Default outbound spam filter policy cannot be removed' }
                })
            }

            if ($RuleIdentity) {
                try {
                    $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
                    $WhatIfPlan += [PSCustomObject]@{
                        Cmdlet = 'Remove-HostedOutboundSpamFilterRule'
                        Parameters = @{ Identity = $RuleIdentity; Confirm = $false }
                    }
                } catch {
                    $WhatIfPlan += [PSCustomObject]@{
                        Note = "Rule $RuleIdentity not found or already removed"
                    }
                }
            } else {
                try {
                    $AssociatedRules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' | Where-Object { $_.HostedOutboundSpamFilterPolicy -eq $ExistingPolicy.Name }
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
                Parameters = @{ Identity = $PolicyIdentity; Confirm = $false }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = "Failed to read existing policy: $($ErrorMessage.NormalizedError)" }
            })
        }
    } elseif ($RuleIdentity) {
        try {
            $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
            $WhatIfPlan += [PSCustomObject]@{
                Cmdlet = 'Remove-HostedOutboundSpamFilterRule'
                Parameters = @{ Identity = $RuleIdentity; Confirm = $false }
            }
        } catch {
            $ErrorMessage = Get-CippException -Exception $_
            return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = @{Results = "Failed to read existing rule: $($ErrorMessage.NormalizedError)" }
            })
        }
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
        
        foreach ($Step in $WhatIfPlan) {
            if ($Step.Cmdlet) {
                $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Step.Cmdlet -cmdParams $Step.Parameters -useSystemMailbox $true
                $Results += "Executed $($Step.Cmdlet) with Identity $($Step.Parameters.Identity)"
            }
        }

        $Result = $Results -join '; '
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to remove outbound spam filter: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @() }
        })
}
