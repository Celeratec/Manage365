function Test-CIPPGuardedWriteRequest {
    <#
    .SYNOPSIS
        Validates the shared ticket, tenant, and rate-limit envelope for a guarded write.
    .DESCRIPTION
        ticketNumber must be 6 to 8 ASCII digits. dryRun accepts only real booleans, 1, and 0.
        TicketNumber and WhatIf are accepted as the same fields. Each worker allows 100
        requests per 10 seconds per caller and 10 writes per minute per tenant. A limited
        request returns Ok false and StatusCode 429. A body that cannot be read fails closed
        with 400 rather than throwing.
    #>
    [CmdletBinding()]
    param(
        $Request,
        [switch]$IsWrite,

        # When true and dryRun/WhatIf/preview are omitted, treat the call as a dry run.
        # Existing callers omit this switch so a missing dryRun still means execute (false).
        [switch]$DefaultDryRun
    )

    try {
        $Source = $Request.Body
        if ($null -ne $Source -and $Source.GetType().FullName -eq 'Newtonsoft.Json.Linq.JObject') {
            $Source = $Source.ToString() | ConvertFrom-Json -AsHashtable -Depth 100
        }

        # Copy into a fresh case-insensitive table so no key casing can hide a field.
        $Body = @{}
        $Entries = [System.Collections.Generic.List[object]]::new()
        if ($Source -is [System.Collections.IDictionary]) {
            foreach ($Entry in $Source.GetEnumerator()) { $Entries.Add(@([string]$Entry.Key, $Entry.Value)) }
        } elseif ($null -ne $Source -and $Source -isnot [string] -and $Source -isnot [valuetype] -and $Source -isnot [System.Collections.IEnumerable]) {
            foreach ($Property in $Source.PSObject.Properties) { $Entries.Add(@($Property.Name, $Property.Value)) }
        }
        foreach ($Entry in $Entries) {
            $Key = $Entry[0]
            $Value = $Entry[1]
            if ($null -ne $Value -and $Value.GetType().FullName -eq 'Newtonsoft.Json.Linq.JValue') { $Value = $Value.Value }
            if ($Body.ContainsKey($Key)) {
                $Existing = $Body[$Key]
                $Same = ($null -eq $Existing -and $null -eq $Value) -or
                    (($Existing -is [string] -or $Existing -is [valuetype]) -and ($Value -is [string] -or $Value -is [valuetype]) -and "$Existing" -ceq "$Value")
                if (-not $Same) { throw "Conflicting values for $Key" }
                continue
            }
            $Body[$Key] = $Value
        }

        $TenantRaw = $Body['tenantFilter']
        if ($null -ne $TenantRaw -and $TenantRaw.GetType().FullName -like 'Newtonsoft.Json.Linq.*') { throw 'Unsupported tenantFilter' }
        $Tenant = [string]($TenantRaw | Select-Object -First 1)
        $TicketRaw = $Body['ticketNumber']
        $Ticket = if ($TicketRaw -is [string] -or $TicketRaw -is [valuetype]) { [string]$TicketRaw } else { '' }
        $ReasonRaw = $Body['reason']
        if ($null -ne $ReasonRaw -and $ReasonRaw.GetType().FullName -like 'Newtonsoft.Json.Linq.*') { throw 'Unsupported reason' }
        $Reason = [string]$ReasonRaw
    } catch {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'Request body is invalid.' }
    }

    if ([string]::IsNullOrWhiteSpace($Tenant)) {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'tenantFilter is required.' }
    }
    if ($Ticket -notmatch '\A[0-9]{6,8}\z') {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'ticketNumber must be 6 to 8 digits.' }
    }

    $DryRunText = $null
    foreach ($Name in @('dryRun', 'WhatIf', 'preview')) {
        $DryRunRaw = $Body[$Name]
        if ($null -eq $DryRunRaw) { continue }
        if ($DryRunRaw -isnot [string] -and $DryRunRaw -isnot [valuetype]) {
            return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'dryRun must be true or false.' }
        }
        if ($null -eq $DryRunText -and "$DryRunRaw" -ne '') { $DryRunText = "$DryRunRaw" }
    }
    $WhatIf = [bool]$DefaultDryRun
    if ($null -ne $DryRunText) {
        if ($DryRunText -notin @('true', 'false', '1', '0', 'True', 'False')) {
            return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'dryRun must be true or false.' }
        }
        $WhatIf = $DryRunText -in @('true', 'True', '1')
    }

    $Caller = 'API'
    $Principal = [string]$Request.Headers.'x-ms-client-principal-name'
    if (-not [string]::IsNullOrWhiteSpace($Principal)) { $Caller = $Principal }

    if (-not $script:CIPPGuardedWriteHits) {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
    }
    $Now = [datetime]::UtcNow
    $WindowStart = $Now.AddMinutes(-1)
    for ($Index = $script:CIPPGuardedWriteHits.Count - 1; $Index -ge 0; $Index--) {
        if ($script:CIPPGuardedWriteHits[$Index].At -le $WindowStart) {
            $script:CIPPGuardedWriteHits.RemoveAt($Index)
        }
    }
    $CallerHits = @($script:CIPPGuardedWriteHits | Where-Object { $_.Caller -eq $Caller -and $_.At -gt $Now.AddSeconds(-10) })
    if ($CallerHits.Count -ge 100) {
        return [pscustomobject]@{ Ok = $false; StatusCode = 429; RetryAfter = 10; Message = 'Too many requests for this caller.' }
    }
    if ($IsWrite) {
        $TenantWrites = @($script:CIPPGuardedWriteHits | Where-Object { $_.Tenant -eq $Tenant -and $_.Write -and $_.At -gt $Now.AddMinutes(-1) })
        if ($TenantWrites.Count -ge 10) {
            return [pscustomobject]@{ Ok = $false; StatusCode = 429; RetryAfter = 60; Message = 'Too many writes for this tenant.' }
        }
    }
    $script:CIPPGuardedWriteHits.Add([pscustomobject]@{ Caller = $Caller; Tenant = $Tenant; Write = [bool]$IsWrite; At = $Now })

    return [pscustomobject]@{
        Ok         = $true
        StatusCode = 200
        Tenant     = $Tenant
        Ticket     = $Ticket
        WhatIf     = $WhatIf
        DryRun     = $WhatIf
        Reason     = $Reason
        Caller     = $Caller
    }
}
