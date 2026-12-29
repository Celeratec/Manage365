function ConvertTo-CIPPOutboundSpamFilterHashtable {
    <#
    .SYNOPSIS
        Converts a request body or query object into a case-insensitive hashtable of plain values.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $InputObject
    )

    $Convert = {
        param($Value)
        if ($null -eq $Value) { return $null }
        $TypeName = $Value.GetType().FullName
        if ($TypeName -eq 'Newtonsoft.Json.Linq.JValue') { return $Value.Value }
        if ($TypeName -eq 'Newtonsoft.Json.Linq.JObject') {
            $Value = $Value.ToString() | ConvertFrom-Json -AsHashtable -Depth 100
        }
        if ($Value -is [System.Collections.IDictionary]) {
            $Table = @{}
            foreach ($Entry in $Value.GetEnumerator()) { $Table[[string]$Entry.Key] = & $Convert $Entry.Value }
            return $Table
        }
        if ($Value -is [System.Management.Automation.PSCustomObject]) {
            $Table = @{}
            foreach ($Property in $Value.PSObject.Properties) { $Table[$Property.Name] = & $Convert $Property.Value }
            return $Table
        }
        if ($Value -is [System.Collections.IList]) {
            $Items = [object[]]::new($Value.Count)
            for ($Index = 0; $Index -lt $Value.Count; $Index++) { $Items[$Index] = & $Convert $Value[$Index] }
            return , $Items
        }
        return $Value
    }

    $Result = & $Convert $InputObject
    if ($Result -is [hashtable]) { return $Result }
    $Table = @{}
    if ($null -ne $Result -and $Result -isnot [string] -and $Result -isnot [valuetype] -and $Result -isnot [System.Collections.IList]) {
        foreach ($Property in $Result.PSObject.Properties) { $Table[$Property.Name] = & $Convert $Property.Value }
    }
    return $Table
}
