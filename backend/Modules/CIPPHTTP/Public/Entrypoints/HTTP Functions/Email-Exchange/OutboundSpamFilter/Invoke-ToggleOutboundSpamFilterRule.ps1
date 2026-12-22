Function Invoke-ToggleOutboundSpamFilterRule {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.ReadWrite
    .DESCRIPTION
        Enables or disables a hosted outbound spam filter rule with Default policy protection, ticket gate, and audit.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $TenantFilter = $Request.Query.tenantFilter ?? $Request.Body.tenantFilter
    $RuleIdentity = $Request.Query.ruleIdentity ?? $Request.Body.ruleIdentity
    $State = $Request.Query.state ?? $Request.Body.state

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

    if (-not $RuleIdentity) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result 'ruleIdentity is required'
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'ruleIdentity is required'; AuditId = $AuditId }
        })
    }

    if ($State -notin @('enable', 'disable')) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -DryRun $Gate.WhatIf -Result 'state must be either "enable" or "disable"'
        return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{Results = 'state must be either "enable" or "disable"'; AuditId = $AuditId }
        })
    }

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

    try {
        $ExistingRule = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $RuleIdentity }
        $Before = $ExistingRule
        
        $PolicyName = $ExistingRule.HostedOutboundSpamFilterPolicy
        if ($PolicyName) {
            $AssociatedPolicy = $null
            try {
                $AssociatedPolicy = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams @{ Identity = $PolicyName }
            } catch {
                $ErrorMessage = Get-CippException -Exception $_
                $Msg = "Failed to read associated policy $PolicyName for rule $RuleIdentity. Error: $($ErrorMessage.NormalizedError)"
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::InternalServerError
                    Body       = @{Results = $Msg; AuditId = $AuditId }
                })
            }
            
            if ($AssociatedPolicy -and ($AssociatedPolicy.Identity -eq 'Default' -or $AssociatedPolicy.IsDefault -eq $true) -and -not $AllowDefault -and $State -eq 'disable') {
                $Msg = 'Disabling rules associated with the Default outbound spam filter policy requires explicit confirmation via allowDefault parameter'
                $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $Gate.WhatIf -Result $Msg
                return ([HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{Results = $Msg; AuditId = $AuditId }
                })
            }
        }

        $Cmdlet = if ($State -eq 'enable') { 'Enable-HostedOutboundSpamFilterRule' } else { 'Disable-HostedOutboundSpamFilterRule' }
        $Params = @{ Identity = $ExistingRule.Identity }

        $WhatIfPlan = @([PSCustomObject]@{
            Cmdlet = $Cmdlet
            Parameters = $Params
        })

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

        $null = New-ExoRequest -tenantid $TenantFilter -cmdlet $Cmdlet -cmdParams $Params -useSystemMailbox $true
        $After = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams @{ Identity = $ExistingRule.Identity }
        $Result = "Set outbound spam filter rule $($ExistingRule.Identity) to $State"
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -After $After -DryRun $false -Result 'Success'
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -sev Info
        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed setting outbound spam filter rule $RuleIdentity to $State. Error: $($ErrorMessage.NormalizedError)"
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $ModifiedRequest.Body -Before $Before -DryRun $false -Result $Result
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $TenantFilter -message $Result -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{Results = $Result; WhatIfPlan = @(); AuditId = $AuditId; Before = $Before; After = $After; ticketNumber = $Gate.Ticket; dryRun = $false }
        })
}
