function Test-CIPPGuardedWriteCooldown {
    <#
    .SYNOPSIS
        Durable per-tenant cooldown for a guarded-write endpoint, backed by table storage.
    .DESCRIPTION
        Returns Ok false with StatusCode 429 when a prior execute for the same Endpoint and Tenant
        is still inside CooldownMinutes. Dry-run callers should skip this check.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Endpoint,

        [Parameter(Mandatory = $true)]
        [string]$Tenant,

        [int]$CooldownMinutes = 10
    )

    try {
        $Table = Get-CIPPTable -TableName 'GuardedWriteCooldown'
        $SafeEndpoint = ConvertTo-CIPPODataFilterValue -Value $Endpoint -Type String
        $SafeTenant = ConvertTo-CIPPODataFilterValue -Value $Tenant -Type String
        $Filter = "PartitionKey eq '$SafeEndpoint' and RowKey eq '$SafeTenant'"
        $Row = Get-CIPPAzDataTableEntity @Table -Filter $Filter | Select-Object -First 1
        if (-not $Row -or [string]::IsNullOrWhiteSpace([string]$Row.LastRunUtc)) {
            return [pscustomobject]@{ Ok = $true; StatusCode = 200 }
        }
        $LastRun = [datetime]::Parse([string]$Row.LastRunUtc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
        $Elapsed = ([datetime]::UtcNow - $LastRun).TotalMinutes
        if ($Elapsed -ge $CooldownMinutes) {
            return [pscustomobject]@{ Ok = $true; StatusCode = 200 }
        }
        $RetryAfter = [Math]::Max(1, [int][Math]::Ceiling(($CooldownMinutes - $Elapsed) * 60))
        return [pscustomobject]@{
            Ok         = $false
            StatusCode = 429
            RetryAfter = $RetryAfter
            Message    = "A CPV refresh for this tenant ran recently. Wait $RetryAfter seconds and try again."
            LastRunUtc = $LastRun.ToString('o')
        }
    } catch {
        # Fail open on storage read errors so a table outage does not block repair.
        Write-Information "Guarded write cooldown check failed for $Endpoint/$Tenant`: $($_.Exception.Message)"
        return [pscustomobject]@{ Ok = $true; StatusCode = 200 }
    }
}
