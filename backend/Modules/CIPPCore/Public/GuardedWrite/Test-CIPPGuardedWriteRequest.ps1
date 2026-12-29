if (-not (Get-Command -Name Get-CIPPGuardedWriteRequestValue -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'Get-CIPPGuardedWriteRequestValue.ps1')
}

function Test-CIPPGuardedWriteRequest {
    <#
    .SYNOPSIS
        Validates the shared ticket, tenant, and rate-limit envelope for a guarded write.
    .DESCRIPTION
        ticketNumber must be 6 to 8 digits. dryRun accepts only real booleans, 1, and 0.
        TicketNumber and WhatIf are accepted as the same fields. Reads Body then Query
        case-insensitively via Get-CIPPGuardedWriteRequestValue so integer tickets,
        TicketNumber casing, query-string fallback, and JSON token bodies all work.
        Each worker allows 100 requests per 10 seconds per caller and 10 writes per
        minute per tenant. A limited request returns Ok false and StatusCode 429.
    #>
    [CmdletBinding()]
    param(
        $Request,
        [switch]$IsWrite,

        # When true and dryRun/WhatIf/preview are omitted, treat the call as a dry run.
        # Existing callers omit this switch so a missing dryRun still means execute (false).
        [switch]$DefaultDryRun
    )

    $Tenant = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('tenantFilter', 'TenantFilter') -BodyOnly
    $Ticket = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('ticketNumber', 'TicketNumber')
    $Reason = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('reason', 'Reason')

    if ([string]::IsNullOrWhiteSpace($Tenant)) {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'tenantFilter is required.' }
    }
    if ([string]::IsNullOrWhiteSpace($Ticket) -or $Ticket -notmatch '^\d{6,8}$') {
        return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'ticketNumber must be 6 to 8 digits.' }
    }

    $DryRunRaw = Get-CIPPGuardedWriteRequestValue -Request $Request -Name @('dryRun', 'WhatIf', 'preview', 'Preview')
    $WhatIf = [bool]$DefaultDryRun
    if ($null -ne $DryRunRaw -and "$DryRunRaw" -ne '') {
        if ("$DryRunRaw" -notin @('true', 'false', '1', '0', 'True', 'False')) {
            return [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'dryRun must be true or false.' }
        }
        $WhatIf = "$DryRunRaw" -in @('true', 'True', '1')
    }

    $Caller = 'API'
    $Headers = Get-CIPPRequestBag -Request $Request -Name Headers
    if ($null -ne $Headers) {
        $Principal = $null
        if ($Headers -is [System.Collections.IDictionary]) {
            foreach ($Key in @($Headers.Keys)) {
                if ([string]::Equals([string]$Key, 'x-ms-client-principal-name', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $Principal = [string]$Headers[$Key]
                    break
                }
            }
        } else {
            $Principal = [string]$Headers.'x-ms-client-principal-name'
        }
        if (-not [string]::IsNullOrWhiteSpace($Principal)) { $Caller = $Principal }
    }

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
        Reason     = if ($null -eq $Reason) { '' } else { $Reason }
        Caller     = $Caller
    }
}
