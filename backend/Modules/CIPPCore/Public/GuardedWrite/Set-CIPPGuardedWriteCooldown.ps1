function Set-CIPPGuardedWriteCooldown {
    <#
    .SYNOPSIS
        Record that a guarded-write execute started for a tenant.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Endpoint,

        [Parameter(Mandatory = $true)]
        [string]$Tenant
    )

    $Table = Get-CIPPTable -TableName 'GuardedWriteCooldown'
    $Entity = @{
        PartitionKey = $Endpoint
        RowKey       = $Tenant
        LastRunUtc   = [datetime]::UtcNow.ToString('o')
    }
    Add-CIPPAzDataTableEntity @Table -Entity $Entity -Force
}
