Function Invoke-ToggleOutboundSpamFilterRule {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Enables or disables a hosted outbound spam filter rule with Default policy protection.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $RuleIdentity = $Request.Query.ruleIdentity ?? $Request.Body.ruleIdentity
    $State = $Request.Query.state ?? $Request.Body.state
    $AllowDefault = [bool]($Request.Query.allowDefault -eq 'true' -or $Request.Body.allowDefault -eq $true)
    $DryRun = [bool]($Request.Query.dryRun -eq 'true' -or $Request.Body.dryRun -eq $true)

    if (-not $RuleIdentity) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'ruleIdentity is required' }
        })
    }

    if ($State -notin @('enable', 'disable')) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'state must be either "enable" or "disable"' }
        })
    }

    try {
        $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
        
        $PolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
        if ($PolicyName) {
            try {
                $AssociatedPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyName }
                if (($AssociatedPolicy.Identity -eq 'Default' -or $AssociatedPolicy.IsDefault -eq $true) -and -not $AllowDefault -and $State -eq 'disable') {
                    return ([HttpResponseContext]@{
                        StatusCode = [HttpStatusCode]::Forbidden
                        Body       = @{Results = 'Disabling rules associated with the Default outbound spam filter policy requires explicit confirmation via allowDefault parameter' }
                    })
                }
            } catch {
            }
        }

        $Cmdlet = if ($State -eq 'enable') { 'Enable-HostedOutboundSpamFilterRule' } else { 'Disable-HostedOutboundSpamFilterRule' }
        $Params = @{ Identity = $RuleIdentity }

        $WhatIfPlan = @([PSCustomObject]@{
            Cmdlet = $Cmdlet
            Parameters = $Params
        })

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

        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Cmdlet -cmdParams $Params -useSystemMailbox $true
        $Result = "Set outbound spam filter rule $RuleIdentity to $State"
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed setting outbound spam filter rule $RuleIdentity to $State. Error: $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @() }
        })
}
