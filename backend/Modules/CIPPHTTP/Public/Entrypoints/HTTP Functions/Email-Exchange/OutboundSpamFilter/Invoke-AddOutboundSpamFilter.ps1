Function Invoke-AddOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Creates a hosted outbound spam filter policy and its associated rule with comprehensive validation and cleanup.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers

    $PolicyParams = @{}
    $RuleParams = @{}
    $Tenants = ($Request.body.selectedTenants).value

    if ($Request.Body.Name) { $PolicyParams.Name = $Request.Body.Name }
    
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

    $ScopeCount = 0
    if ($Request.Body.From) { 
        $RuleParams.From = $Request.Body.From 
        $ScopeCount++
    }
    if ($Request.Body.SenderDomainIs) { 
        $RuleParams.SenderDomainIs = $Request.Body.SenderDomainIs 
        $ScopeCount++
    }
    if ($Request.Body.FromMemberOf) { 
        $RuleParams.FromMemberOf = $Request.Body.FromMemberOf 
        $ScopeCount++
    }

    if ($ScopeCount -eq 0) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'At least one rule scope parameter (From, SenderDomainIs, or FromMemberOf) is required to prevent tenant-wide application' }
        })
    }

    if ($null -ne $Request.Body.Priority) { 
        $RuleParams.Priority = [int]$Request.Body.Priority 
    }
    if ($null -ne $Request.Body.Enabled) { 
        $RuleParams.Enabled = [bool]$Request.Body.Enabled 
    } else {
        $RuleParams.Enabled = $true
    }

    if (-not $PolicyParams.Name) {
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'Name is required' }
        })
    }

    $AllowedTenants = Test-CippAccess -Request $Request -TenantList
    if ($AllowedTenants -ne 'AllTenants') {
        $AllTenants = Get-Tenants -IncludeErrors
        $AllowedTenantList = $AllTenants | Where-Object { $_.customerId -in $AllowedTenants }
        $Tenants = $Tenants | Where-Object { $_ -in $AllowedTenantList.defaultDomainName }
    }

    $Failed = 0
    $Result = foreach ($TenantFilter in $tenants) {
        try {
            $CreatedPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-HostedOutboundSpamFilterPolicy' -cmdParams $PolicyParams
            $CreatedPolicyIdentity = $CreatedPolicy.Identity
            $CreatedPolicyGuid = $CreatedPolicy.Guid
            $CreatedPolicyName = $CreatedPolicy.Name

            try {
                $RuleParams.Name = $PolicyParams.Name
                $RuleParams.HostedOutboundSpamFilterPolicy = $PolicyParams.Name
                
                $CreatedRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'New-HostedOutboundSpamFilterRule' -cmdParams $RuleParams
                $CreatedRuleIdentity = $CreatedRule.Identity
                $CreatedRuleGuid = $CreatedRule.Guid
                $CreatedRuleName = $CreatedRule.Name

                $SuccessMsg = "Successfully created outbound spam filter policy '$CreatedPolicyName' (GUID: $CreatedPolicyGuid) and rule '$CreatedRuleName' (GUID: $CreatedRuleGuid) for $TenantFilter."
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $SuccessMsg -sev Info
                $SuccessMsg
            } catch {
                $RuleErrorMessage = Get-CippException -Exception $_
                try {
                    $null = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Remove-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $CreatedPolicyIdentity; Confirm = $false }
                    $CleanupMsg = "Rule creation failed for $($TenantFilter), successfully removed orphaned policy '$CreatedPolicyName'. Error: $($RuleErrorMessage.NormalizedError)"
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $CleanupMsg -sev Error -LogData $RuleErrorMessage
                    $Failed++
                    $CleanupMsg
                } catch {
                    $CleanupErrorMessage = Get-CippException -Exception $_
                    $PartialMsg = "Rule creation failed and policy cleanup failed for $($TenantFilter). Policy '$CreatedPolicyName' (GUID: $CreatedPolicyGuid) may be orphaned. Rule error: $($RuleErrorMessage.NormalizedError). Cleanup error: $($CleanupErrorMessage.NormalizedError)"
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $PartialMsg -sev Error -LogData $CleanupErrorMessage
                    $Failed++
                    $PartialMsg
                }
            }
        } catch {
            $Failed++
            $ErrorMessage = Get-CippException -Exception $_
            $FailMsg = "Could not create outbound spam filter policy for $($TenantFilter): $($ErrorMessage.NormalizedError)"
            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $FailMsg -sev Error -LogData $ErrorMessage
            $FailMsg
        }
    }

    return ([HttpResponseContext]@{
            StatusCode = Get-CippBulkStatusCode -Total @($Tenants).Count -Failed $Failed
            Body       = @{Results = @($Result) }
        })
}
