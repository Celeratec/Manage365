function New-CIPPOutboundSpamFilterGuardedRequest {
    <#
    .SYNOPSIS
        Builds the request that the outbound spam filter endpoints pass to Test-CIPPGuardedWriteRequest.
    .DESCRIPTION
        Copies the body (hashtable, IDictionary, PSCustomObject, or JObject) into a case-insensitive
        hashtable and fills missing keys from the query string. tenantFilter is always the tenant
        the endpoint resolved, so a body or query value cannot change the gated tenant. ticketNumber
        is read from the body first and the query string second, whatever the key casing, and is
        stored as a string. Keys in ExcludeKeys are never copied from either source. dryRun,
        WhatIf, and preview are one alias group: if the body supplies any of them, none of them
        are copied from the query string.
    #>
    [CmdletBinding()]
    param(
        $Request,

        [AllowNull()]
        [AllowEmptyString()]
        $TenantFilter,

        [string[]]$ExcludeKeys = @()
    )

    $Excluded = @('tenantFilter') + @($ExcludeKeys)
    # The gate reads dryRun, then WhatIf, then preview. Treat them as one alias group so a
    # body WhatIf/preview cannot be overridden by a query dryRun (or the reverse).
    $DryRunAliases = @('dryRun', 'WhatIf', 'preview', 'Preview')
    $Body = @{ tenantFilter = $TenantFilter }
    $BodyHasDryRunAlias = $false

    $Conflicts = [System.Collections.Generic.List[string]]::new()
    $Sources = @(
        (ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Request.Body -Conflicts $Conflicts)
        (ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Request.Query -Conflicts $Conflicts)
    )
    if ($Conflicts.Count -gt 0 -or $Request.HasConflictingKeys -eq $true) {
        # Hand the gate a conflicting pair so it rejects the request with 400.
        $Conflict = [System.Collections.Generic.Dictionary[string, object]]::new()
        $Conflict['tenantFilter'] = $TenantFilter
        $Conflict['dryRun'] = $true
        $Conflict['DryRun'] = $false
        return @{ Body = $Conflict; Headers = $Request.Headers }
    }
    for ($SourceIndex = 0; $SourceIndex -lt $Sources.Count; $SourceIndex++) {
        $Values = $Sources[$SourceIndex]
        $SkipDryRunAliases = $SourceIndex -gt 0 -and $BodyHasDryRunAlias
        foreach ($Key in @($Values.Keys)) {
            if ($Key -in $Excluded) { continue }
            if ($SkipDryRunAliases -and ($Key -in $DryRunAliases)) { continue }
            if ($Body.ContainsKey($Key)) {
                # Only an absent or blank ticket falls back to the query string.
                $Existing = $Body[$Key]
                $BlankTicket = $Key -eq 'ticketNumber' -and ($null -eq $Existing -or ($Existing -is [string] -and [string]::IsNullOrWhiteSpace($Existing)))
                if (-not $BlankTicket) { continue }
            }
            $Body[$Key] = $Values[$Key]
        }

        if ($SourceIndex -eq 0) {
            foreach ($Alias in $DryRunAliases) {
                if (-not $Body.ContainsKey($Alias)) { continue }
                $AliasValue = $Body[$Alias]
                if ($null -ne $AliasValue -and "$AliasValue" -ne '') {
                    $BodyHasDryRunAlias = $true
                    break
                }
            }
        }
    }

    $Ticket = $Body['ticketNumber']
    if ($Ticket -is [string] -or $Ticket -is [int] -or $Ticket -is [long]) {
        $Body['ticketNumber'] = [string]$Ticket
    } else {
        # Anything else (arrays, objects, booleans, fractions) fails the gate.
        $Body['ticketNumber'] = $null
    }

    return @{ Body = $Body; Headers = $Request.Headers }
}
