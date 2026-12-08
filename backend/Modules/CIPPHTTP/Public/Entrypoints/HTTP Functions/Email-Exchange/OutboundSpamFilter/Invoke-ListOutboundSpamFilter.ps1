Function Invoke-ListOutboundSpamFilter {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Exchange.SpamFilter.Read
    .DESCRIPTION
        Lists hosted outbound spam filter policies joined with their rules in Exchange Online Protection.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    
    $TenantFilter = $request.Query.tenantfilter
    $SkipCache = [bool]($request.Query.SkipCache -eq 'true')

    try {
        $CmdParams = @{}
        if ($SkipCache) {
            $CmdParams.SkipCache = $true
        }

        $Policies = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterPolicy' -cmdParams $CmdParams | Select-Object * -ExcludeProperty *odata*, *data.type*
        $Rules = New-ExoRequest -tenantid $TenantFilter -cmdlet 'Get-HostedOutboundSpamFilterRule' -cmdParams $CmdParams | Select-Object * -ExcludeProperty *odata*, *data.type*

        $GraphRequest = $Policies | Select-Object *, 
            @{l = 'RuleName'; e = { 
                $policyName = $_.Name
                ($Rules | Where-Object HostedOutboundSpamFilterPolicy -EQ $policyName).Name 
            }},
            @{l = 'RuleState'; e = { 
                $policyName = $_.Name
                ($Rules | Where-Object HostedOutboundSpamFilterPolicy -EQ $policyName).State 
            }},
            @{l = 'RuleEnabled'; e = { 
                $policyName = $_.Name
                ($Rules | Where-Object HostedOutboundSpamFilterPolicy -EQ $policyName).Enabled 
            }},
            @{l = 'RulePriority'; e = { 
                $policyName = $_.Name
                ($Rules | Where-Object HostedOutboundSpamFilterPolicy -EQ $policyName).Priority 
            }},
            @{l = 'RuleGuid'; e = { 
                $policyName = $_.Name
                ($Rules | Where-Object HostedOutboundSpamFilterPolicy -EQ $policyName).Guid 
            }}

        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-NormalizedError -Message $_.Exception.Message
        $StatusCode = [HttpStatusCode]::InternalServerError
        $GraphRequest = $ErrorMessage
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @($GraphRequest)
        })
}
