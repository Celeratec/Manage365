function New-CIPPGuardedWriteModifiedRequest {
    <#
    .SYNOPSIS
        Builds a request for Test-CIPPGuardedWriteRequest with a locked tenantFilter.
    .DESCRIPTION
        Copies Body and Query into a case-insensitive hashtable Body, skipping
        ExcludeBodyKeys (always includes tenantFilter so a body value cannot override
        the gated tenant). Normalizes JObject/PSCustomObject/IDictionary bodies so
        ticketNumber and siblings are not dropped when PSObject.Properties is empty.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Request,

        [Parameter(Mandatory)]
        [string]$TenantFilter,

        [string[]]$ExcludeBodyKeys = @('tenantFilter')
    )

    $Exclude = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($Key in @($ExcludeBodyKeys + @('tenantFilter'))) {
        if (-not [string]::IsNullOrWhiteSpace($Key)) { [void]$Exclude.Add($Key) }
    }

    $Headers = Get-CIPPRequestBag -Request $Request -Name Headers
    $Modified = @{
        Body    = @{ tenantFilter = $TenantFilter }
        Headers = if ($null -ne $Headers) { $Headers } else { @{} }
    }

    $Body = Get-CIPPRequestBag -Request $Request -Name Body
    $BodyHash = ConvertTo-CIPPGuardedWriteHashtable -InputObject $Body
    if ($BodyHash) {
        foreach ($Key in @($BodyHash.Keys)) {
            if (-not $Exclude.Contains([string]$Key)) {
                $Modified.Body[[string]$Key] = $BodyHash[$Key]
            }
        }
    }

    $Query = Get-CIPPRequestBag -Request $Request -Name Query
    $QueryHash = ConvertTo-CIPPGuardedWriteHashtable -InputObject $Query
    if ($QueryHash) {
        foreach ($Key in @($QueryHash.Keys)) {
            if (-not $Modified.Body.ContainsKey([string]$Key)) {
                $Modified.Body[[string]$Key] = $QueryHash[$Key]
            }
        }
    }

    # Unary comma: Hashtable is IEnumerable (DictionaryEntry); do not unroll into the pipeline.
    return , $Modified
}
