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

    $Body = $null
    try {
        $RawBody = $Request.Body
        if ($null -eq $RawBody -or $RawBody -is [string] -or $RawBody -is [valuetype]) {
            $Body = @{}
        } elseif ($RawBody.GetType().FullName -eq 'Newtonsoft.Json.Linq.JObject') {
            $Body = $RawBody.ToString() | ConvertFrom-Json -AsHashtable -Depth 100
        } elseif ($RawBody -is [System.Collections.IDictionary]) {
            $Body = $RawBody
        } else {
            $Body = @{}
            foreach ($Property in $RawBody.PSObject.Properties) { $Body[$Property.Name] = $Property.Value }
        }
    } catch {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'Request body is invalid.' }
    }

    $Tenant = Get-CIPPGuardedWritePlainString -Value $Body['tenantFilter']
    if ([string]::IsNullOrWhiteSpace($Tenant)) {
        $Tenant = Get-CIPPGuardedWritePlainString -Value $Body['TenantFilter']
    }

    $TicketRaw = $Body['ticketNumber']
    if ($null -eq $TicketRaw -or ($TicketRaw -is [string] -and [string]::IsNullOrWhiteSpace($TicketRaw))) {
        $TicketRaw = $Body['TicketNumber']
    }
    if ($TicketRaw -is [System.Collections.IList] -and $TicketRaw -isnot [string]) {
        $Ticket = ''
    } else {
        $Ticket = Get-CIPPGuardedWritePlainString -Value $TicketRaw
    }

    $Reason = Get-CIPPGuardedWritePlainString -Value $Body['reason']
    if ([string]::IsNullOrWhiteSpace($Reason)) {
        $Reason = Get-CIPPGuardedWritePlainString -Value $Body['Reason']
    }

    if ([string]::IsNullOrWhiteSpace($Tenant)) {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'tenantFilter is required.' }
    }
    if ($Ticket -cnotmatch '\A[0-9]{6,8}\z') {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'ticketNumber must be 6 to 8 digits.' }
    }

    $DryRunRaw = $Body['dryRun']
    if ($null -eq $DryRunRaw -or (Get-CIPPGuardedWritePlainString -Value $DryRunRaw) -eq '') { $DryRunRaw = $Body['WhatIf'] }
    if ($null -eq $DryRunRaw -or (Get-CIPPGuardedWritePlainString -Value $DryRunRaw) -eq '') { $DryRunRaw = $Body['preview'] }
    if ($null -eq $DryRunRaw -or (Get-CIPPGuardedWritePlainString -Value $DryRunRaw) -eq '') { $DryRunRaw = $Body['Preview'] }
    $WhatIf = [bool]$DefaultDryRun
    if ($null -ne $DryRunRaw -and "$DryRunRaw" -ne '') {
        if ($DryRunRaw -is [System.Collections.IList] -and $DryRunRaw -isnot [string]) {
            return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'dryRun must be true or false.' }
        }
        $DryRunText = Get-CIPPGuardedWritePlainString -Value $DryRunRaw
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

function Get-CIPPGuardedWritePlainString {
    <#
    .SYNOPSIS
        Stringifies a guarded-write body value without throwing on Newtonsoft tokens.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) { return '' }
    if ($Value.GetType().FullName -eq 'Newtonsoft.Json.Linq.JValue') { $Value = $Value.Value }
    if ($null -eq $Value) { return '' }
    if ($Value -is [System.Collections.IList] -and $Value -isnot [string]) {
        return [string]($Value | Select-Object -First 1)
    }
    return [string]$Value
}
