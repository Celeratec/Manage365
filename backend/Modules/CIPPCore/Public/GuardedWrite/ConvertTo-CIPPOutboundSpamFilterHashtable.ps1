function ConvertTo-CIPPOutboundSpamFilterHashtable {
    <#
    .SYNOPSIS
        Converts a request body or query object into a case-insensitive hashtable.
    .DESCRIPTION
        Accepts a hashtable, IDictionary, PSCustomObject, or Newtonsoft JObject. JValue tokens
        become their .Value, JArray tokens become Object[], and nested JObject tokens become
        hashtables. Returns an empty hashtable when the input is null or a scalar.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $InputObject
    )

    if ($null -eq $InputObject -or $InputObject -is [string] -or $InputObject -is [valuetype]) {
        return @{}
    }

    $Source = $InputObject
    if ($Source.GetType().FullName -eq 'Newtonsoft.Json.Linq.JObject') {
        $Source = $Source.ToString() | ConvertFrom-Json -AsHashtable -Depth 100
    }

    $Result = @{}
    if ($Source -is [System.Collections.IDictionary]) {
        foreach ($Entry in $Source.GetEnumerator()) {
            Set-CIPPOutboundSpamFilterHashtableValue -Table $Result -Key ([string]$Entry.Key) -Value $Entry.Value
        }
    } else {
        foreach ($Property in $Source.PSObject.Properties) {
            Set-CIPPOutboundSpamFilterHashtableValue -Table $Result -Key $Property.Name -Value $Property.Value
        }
    }
    return $Result
}

function Set-CIPPOutboundSpamFilterHashtableValue {
    [CmdletBinding()]
    param(
        [System.Collections.IDictionary]$Table,
        [string]$Key,
        [AllowNull()]$Value
    )

    $Converted = ConvertTo-CIPPOutboundSpamFilterPlainValue -Value $Value
    # Keep lists as Object[] even when they have one element; hashtable assignment unwraps bare arrays.
    if ($Converted -is [System.Collections.IList] -and $Converted -isnot [string]) {
        $Table[$Key] = [object[]]@($Converted)
    } else {
        $Table[$Key] = $Converted
    }
}

function ConvertTo-CIPPOutboundSpamFilterPlainValue {
    <#
    .SYNOPSIS
        Unwraps Newtonsoft tokens and list values for outbound spam filter request bodies.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) { return $null }

    $TypeName = $Value.GetType().FullName
    if ($TypeName -eq 'Newtonsoft.Json.Linq.JValue') { return $Value.Value }
    if ($TypeName -eq 'Newtonsoft.Json.Linq.JObject') {
        return ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Value
    }
    if ($TypeName -eq 'Newtonsoft.Json.Linq.JArray' -or ($Value -is [System.Collections.IList] -and $Value -isnot [string])) {
        $Items = [System.Collections.Generic.List[object]]::new()
        foreach ($Item in $Value) {
            $Items.Add((ConvertTo-CIPPOutboundSpamFilterPlainValue -Value $Item))
        }
        Write-Output -NoEnumerate ([object[]]$Items.ToArray())
        return
    }
    if ($Value -is [System.Collections.IDictionary]) {
        return ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Value
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        return ConvertTo-CIPPOutboundSpamFilterHashtable -InputObject $Value
    }
    return $Value
}
