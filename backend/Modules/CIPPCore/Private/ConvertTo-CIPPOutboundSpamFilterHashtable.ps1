function ConvertTo-CIPPOutboundSpamFilterHashtable {
    <#
    .SYNOPSIS
        Converts a request body or query object into a case-insensitive hashtable of plain values.
    .DESCRIPTION
        Keys that differ only by case and hold different values are recorded in Conflicts.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $InputObject,

        [System.Collections.Generic.List[string]]$Conflicts
    )

    if ($null -eq $Conflicts) { $Conflicts = [System.Collections.Generic.List[string]]::new() }

    $Add = {
        param($Table, [string]$Key, $Value, $Found)
        if ($Table.ContainsKey($Key)) {
            $Existing = $Table[$Key]
            $Same = ($null -eq $Existing -and $null -eq $Value) -or
                (($Existing -is [string] -or $Existing -is [valuetype]) -and ($Value -is [string] -or $Value -is [valuetype]) -and "$Existing" -ceq "$Value")
            if (-not $Same) { $Found.Add($Key) }
            return
        }
        $Table[$Key] = $Value
    }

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
            foreach ($Entry in $Value.GetEnumerator()) {
                $Item = & $Convert $Entry.Value
                & $Add $Table ([string]$Entry.Key) $Item $Conflicts
            }
            return $Table
        }
        if ($Value -is [System.Management.Automation.PSCustomObject]) {
            $Table = @{}
            foreach ($Property in $Value.PSObject.Properties) {
                $Item = & $Convert $Property.Value
                & $Add $Table $Property.Name $Item $Conflicts
            }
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
        foreach ($Property in $Result.PSObject.Properties) {
            $Item = & $Convert $Property.Value
            & $Add $Table $Property.Name $Item $Conflicts
        }
    }
    return $Table
}
