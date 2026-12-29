function New-CIPPOutboundSpamFilterGuardedRequest {
    <#
    .SYNOPSIS
        Builds the request that the outbound spam filter endpoints pass to Test-CIPPGuardedWriteRequest.
    .DESCRIPTION
        Copies the body (hashtable, IDictionary, PSCustomObject, or JObject) into a case-insensitive
        hashtable and fills missing keys from the query string. tenantFilter is always the tenant
        the endpoint resolved, so a body or query value cannot change the gated tenant. ticketNumber
        is read from the body first and the query string second, whatever the key casing, and is
        stored as a string. Keys in ExcludeKeys are never copied from either source.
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
    $Body = @{ tenantFilter = $TenantFilter }

    foreach ($Source in @($Request.Body, $Request.Query)) {
        if ($null -eq $Source -or $Source -is [string] -or $Source -is [valuetype]) { continue }

        $InputObject = $Source
        if ($Source.GetType().FullName -eq 'Newtonsoft.Json.Linq.JObject') {
            $InputObject = $Source.ToString() | ConvertFrom-Json -AsHashtable -Depth 100
        }

        $Values = @{}
        if ($InputObject -is [System.Collections.IDictionary]) {
            foreach ($Entry in $InputObject.GetEnumerator()) { $Values[[string]$Entry.Key] = $Entry.Value }
        } else {
            foreach ($Property in $InputObject.PSObject.Properties) { $Values[$Property.Name] = $Property.Value }
        }

        foreach ($Key in $Values.Keys) {
            if ($Key -in $Excluded) { continue }
            if ($Body.ContainsKey($Key)) {
                # Only an absent or blank ticket falls back to the query string.
                $Existing = $Body[$Key]
                $BlankTicket = $Key -eq 'ticketNumber' -and ($null -eq $Existing -or ($Existing -is [string] -and [string]::IsNullOrWhiteSpace($Existing)))
                if (-not $BlankTicket) { continue }
            }
            $Body[$Key] = $Values[$Key]
        }
    }

    $Ticket = $Body['ticketNumber']
    if ($Ticket -is [System.Collections.IList] -and $Ticket.Count -eq 1) { $Ticket = $Ticket[0] }
    if ($Ticket -is [string] -or $Ticket -is [int] -or $Ticket -is [long]) {
        $Body['ticketNumber'] = [string]$Ticket
    } else {
        # Anything else (multi-value arrays, objects, booleans, fractions) fails the gate.
        $Body['ticketNumber'] = $null
    }

    return @{ Body = $Body; Headers = $Request.Headers }
}
