function Merge-CIPPTransportRuleGuardedRequestBody {
    <#
    .SYNOPSIS
        Copies guarded envelope fields from Query onto Body when Body omits them.
    #>
    [CmdletBinding()]
    param($Request)

    if ($null -eq $Request) { return $Request }
    $Body = $Request.Body
    if ($null -eq $Body) {
        $Body = [pscustomobject]@{}
        $Request | Add-Member -NotePropertyName Body -NotePropertyValue $Body -Force
    }
    $Query = $Request.Query
    if ($null -eq $Query) { return $Request }

    $Hashtable = @{}
    foreach ($Prop in $Body.PSObject.Properties) {
        $Hashtable[$Prop.Name] = $Prop.Value
    }
    foreach ($Name in @('ticketNumber', 'TicketNumber', 'dryRun', 'WhatIf', 'preview', 'Preview', 'reason', 'Reason', 'tenantFilter', 'confirmRuleName')) {
        $Existing = $Hashtable[$Name]
        if (($null -eq $Existing -or "$Existing" -eq '') -and $null -ne $Query.$Name -and "$($Query.$Name)" -ne '') {
            $Hashtable[$Name] = $Query.$Name
        }
    }
    $Request | Add-Member -NotePropertyName Body -NotePropertyValue ([pscustomobject]$Hashtable) -Force
    return $Request
}
