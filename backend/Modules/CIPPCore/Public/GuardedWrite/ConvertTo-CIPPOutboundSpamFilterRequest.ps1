function ConvertTo-CIPPOutboundSpamFilterRequest {
    <#
    .SYNOPSIS
        Returns a copy of an outbound spam filter request whose Body and Query are plain hashtables.
    .DESCRIPTION
        Body and Query may be a hashtable, IDictionary, PSCustomObject, or Newtonsoft JObject.
        Newtonsoft tokens are unwrapped and lists keep their shape. The caller's request is not changed.
        HasConflictingKeys is true when Body or Query repeats a key in another casing with a different value.
    #>
    [CmdletBinding()]
    param($Request)

    $Copy = [ordered]@{}
    if ($Request -is [System.Collections.IDictionary]) {
        foreach ($Entry in $Request.GetEnumerator()) { $Copy[[string]$Entry.Key] = $Entry.Value }
    } elseif ($null -ne $Request) {
        foreach ($Property in $Request.PSObject.Properties) { $Copy[$Property.Name] = $Property.Value }
    }
    $Conflicts = [System.Collections.Generic.List[string]]::new()
    $Copy['Body'] = ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Copy['Body'] -Conflicts $Conflicts
    $Copy['Query'] = ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Copy['Query'] -Conflicts $Conflicts
    $Copy['HasConflictingKeys'] = $Conflicts.Count -gt 0
    return [pscustomobject]$Copy
}
