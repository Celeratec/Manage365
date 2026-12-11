function Save-CIPPCPVTenantRow {
    <#
    .SYNOPSIS
        Persist a cpvtenants status row for one customer.
    .DESCRIPTION
        Matches the finally-block shape used by Push-UpdatePermissionsQueue: LastApply, LastStatus,
        optional LastError, ConsentAttempts (cleared on success / incremented when consent was
        attempted / carried forward otherwise), and LastResetUtc (set on reset or carried forward).
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$CustomerId,

        [Parameter(Mandatory = $true)]
        [string]$Status,

        [string]$FailureMessage,

        $ConsentRow,

        [bool]$ConsentAttempted = $false,

        [int]$Attempts = 0,

        [bool]$ResetSP = $false
    )

    $CpvTable = Get-CIPPTable -TableName cpvtenants
    $UnixTime = [int64](([datetime]::UtcNow) - (Get-Date '1/1/1970')).TotalSeconds
    $GraphRequest = @{
        LastApply     = "$UnixTime"
        LastStatus    = "$Status"
        applicationId = "$($env:ApplicationID)"
        Tenant        = "$CustomerId"
        PartitionKey  = 'Tenant'
        RowKey        = "$CustomerId"
    }
    if ($FailureMessage) {
        $GraphRequest.LastError = "$FailureMessage"
    }

    # Failed re-consent counter drives the reset escalation; cleared on success.
    if ($Status -eq 'Success') {
        $GraphRequest.ConsentAttempts = '0'
    } elseif ($ConsentAttempted) {
        $GraphRequest.ConsentAttempts = "$($Attempts + 1)"
    } elseif ($ConsentRow.ConsentAttempts) {
        $GraphRequest.ConsentAttempts = "$($ConsentRow.ConsentAttempts)"
    }
    # The row is replaced, not merged - carry these forward or the weekly limit re-arms.
    if ($ResetSP) {
        $GraphRequest.LastResetUtc = ([datetime]::UtcNow.ToString('o'))
    } elseif ($ConsentRow.LastResetUtc) {
        $GraphRequest.LastResetUtc = "$($ConsentRow.LastResetUtc)"
    }

    Add-CIPPAzDataTableEntity @CpvTable -Entity $GraphRequest -Force
    return $GraphRequest
}
