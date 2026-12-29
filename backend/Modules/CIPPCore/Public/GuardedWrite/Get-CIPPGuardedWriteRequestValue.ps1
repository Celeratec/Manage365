function Get-CIPPRequestBag {
    <#
    .SYNOPSIS
        Reads Body, Query, Headers, or Params from a request case-insensitively.
    .DESCRIPTION
        Azure Functions may expose the request as a case-sensitive dictionary with
        lowercase keys (body/query). Property access like $Request.Body then returns
        null even when $Request.body is present. This helper finds either casing.
        Enumerable bodies (e.g. Newtonsoft JObject) are returned with unary comma so
        PowerShell does not unroll them into JProperty arrays.
    #>
    [CmdletBinding()]
    param(
        $Request,

        [Parameter(Mandatory)]
        [ValidateSet('Body', 'Query', 'Headers', 'Params')]
        [string]$Name
    )

    if ($null -eq $Request) { return $null }

    if ($Request -is [System.Collections.IDictionary]) {
        foreach ($Key in @($Request.Keys)) {
            if ([string]::Equals([string]$Key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
                return , $Request[$Key]
            }
        }
        return $null
    }

    return , $Request.$Name
}

function ConvertTo-CIPPGuardedWritePlainValue {
    <#
    .SYNOPSIS
        Unwraps JSON tokens and nested dictionaries into plain PowerShell values.
    #>
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) { return $null }

    $TypeName = $Value.GetType().FullName
    if ($TypeName -eq 'Newtonsoft.Json.Linq.JValue') {
        return , $Value.Value
    }
    if ($TypeName -match '^Newtonsoft\.Json\.Linq\.J(Object|Array)$') {
        try {
            return , (ConvertTo-CIPPGuardedWriteHashtable -InputObject ($Value.ToString() | ConvertFrom-Json -AsHashtable -Depth 100))
        } catch {
            return , $Value.ToString()
        }
    }

    if ($Value -is [string] -or $Value -is [bool] -or $Value -is [byte] -or $Value -is [int16] -or $Value -is [uint16] -or
        $Value -is [int] -or $Value -is [uint32] -or $Value -is [long] -or $Value -is [uint64] -or
        $Value -is [double] -or $Value -is [decimal] -or $Value -is [float]) {
        return , $Value
    }

    if ($Value -is [System.Collections.IDictionary]) {
        return , (ConvertTo-CIPPGuardedWriteHashtable -InputObject $Value)
    }

    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        return , @($Value | ForEach-Object { ConvertTo-CIPPGuardedWritePlainValue -Value $_ })
    }

    return , $Value
}

function ConvertTo-CIPPGuardedWriteHashtable {
    <#
    .SYNOPSIS
        Normalizes a request body/query object into a case-insensitive hashtable.
    .DESCRIPTION
        Handles Hashtable, IDictionary, PSCustomObject, and Newtonsoft JObject. JObject
        does not populate PSObject.Properties, so a naive property copy drops ticketNumber
        and every other field. Values are unwrapped to plain .NET types.
    #>
    [CmdletBinding()]
    param($InputObject)

    if ($null -eq $InputObject) { return $null }

    # Guard: arrays are not request bodies. Returning their Length/Rank props would
    # silently drop ticketNumber (seen when JObject was pipeline-unrolled to JProperty[]).
    if ($InputObject -is [Array] -or ($InputObject -is [System.Collections.IList] -and $InputObject -isnot [string] -and $InputObject -isnot [System.Collections.IDictionary])) {
        $TypeName = $InputObject.GetType().FullName
        if ($TypeName -ne 'Newtonsoft.Json.Linq.JObject' -and $TypeName -ne 'Newtonsoft.Json.Linq.JArray') {
            return $null
        }
    }

    if ($InputObject -is [string]) {
        $Trimmed = $InputObject.Trim()
        if ($Trimmed.StartsWith('{') -or $Trimmed.StartsWith('[')) {
            try {
                return , (ConvertTo-CIPPGuardedWriteHashtable -InputObject ($Trimmed | ConvertFrom-Json -AsHashtable -Depth 100))
            } catch {
                return $null
            }
        }
        return $null
    }

    $TypeName = $InputObject.GetType().FullName
    if ($TypeName -eq 'Newtonsoft.Json.Linq.JObject' -or $TypeName -eq 'Newtonsoft.Json.Linq.JToken') {
        try {
            return , (ConvertTo-CIPPGuardedWriteHashtable -InputObject ($InputObject.ToString() | ConvertFrom-Json -AsHashtable -Depth 100))
        } catch {
            return , @{}
        }
    }

    $Out = @{}
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($Key in @($InputObject.Keys)) {
            $Out[[string]$Key] = ConvertTo-CIPPGuardedWritePlainValue -Value $InputObject[$Key]
        }
        return , $Out
    }

    $NoteProps = @($InputObject.PSObject.Properties | Where-Object { $_.MemberType -eq 'NoteProperty' })
    if ($NoteProps.Count -gt 0) {
        foreach ($Prop in $NoteProps) {
            $Out[$Prop.Name] = ConvertTo-CIPPGuardedWritePlainValue -Value $Prop.Value
        }
        return , $Out
    }

    # JObject and some adapters expose data via JSON more reliably than PSObject.Properties.
    try {
        $Json = $InputObject | ConvertTo-Json -Depth 100 -Compress -ErrorAction Stop
        if ($Json -and ($Json.Trim().StartsWith('{') -or $Json.Trim().StartsWith('['))) {
            return , (ConvertTo-CIPPGuardedWriteHashtable -InputObject ($Json | ConvertFrom-Json -AsHashtable -Depth 100))
        }
    } catch {
        # fall through
    }

    return , $Out
}

function Get-CIPPGuardedWriteRequestValue {
    <#
    .SYNOPSIS
        Reads a guarded-write field from Body (then Query) case-insensitively.
    .DESCRIPTION
        Accepts string or integer ticket numbers, TicketNumber casing, and query-string
        fallback. Unwraps single-element arrays and JSON tokens without piping
        enumerable tokens through Select-Object (which breaks Newtonsoft JValue).
    #>
    [CmdletBinding()]
    param(
        $Request,

        [Parameter(Mandatory)]
        [string[]]$Name,

        [switch]$BodyOnly,

        [switch]$QueryOnly
    )

    $Sources = [System.Collections.Generic.List[object]]::new()
    if (-not $QueryOnly) {
        $Body = Get-CIPPRequestBag -Request $Request -Name Body
        if ($null -ne $Body) { [void]$Sources.Add($Body) }
    }
    if (-not $BodyOnly) {
        $Query = Get-CIPPRequestBag -Request $Request -Name Query
        if ($null -ne $Query) { [void]$Sources.Add($Query) }
    }

    foreach ($Source in $Sources) {
        # If a prior call unrolled a JObject into JProperty[], rebuild from those.
        if ($Source -is [Array] -and @($Source).Count -gt 0 -and @($Source)[0].GetType().FullName -eq 'Newtonsoft.Json.Linq.JProperty') {
            $Rebuilt = [Newtonsoft.Json.Linq.JObject]::new()
            foreach ($Prop in @($Source)) { $Rebuilt.Add($Prop.Name, $Prop.Value) }
            $Source = $Rebuilt
        }

        foreach ($CandidateName in $Name) {
            $Raw = $null

            $TypeName = if ($null -ne $Source) { $Source.GetType().FullName } else { $null }
            if ($TypeName -eq 'Newtonsoft.Json.Linq.JObject') {
                $Token = $Source[$CandidateName]
                if ($null -eq $Token) {
                    foreach ($Prop in $Source.Properties()) {
                        if ([string]::Equals($Prop.Name, $CandidateName, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $Token = $Prop.Value
                            break
                        }
                    }
                }
                if ($null -ne $Token) {
                    if ($Token.GetType().FullName -eq 'Newtonsoft.Json.Linq.JValue') {
                        $Raw = $Token.Value
                    } else {
                        $Raw = $Token.ToString()
                    }
                }
            } elseif ($Source -is [System.Collections.IDictionary]) {
                foreach ($Key in @($Source.Keys)) {
                    if ([string]::Equals([string]$Key, $CandidateName, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $Raw = $Source[$Key]
                        break
                    }
                }
            } else {
                $Prop = $null
                foreach ($Candidate in @($Source.PSObject.Properties)) {
                    if ($Candidate.MemberType -eq 'NoteProperty' -and $Candidate.Name -eq $CandidateName) {
                        $Prop = $Candidate
                        break
                    }
                }
                if ($Prop) {
                    $Raw = $Prop.Value
                }
            }

            if ($null -eq $Raw) { continue }

            $RawType = $Raw.GetType().FullName
            if ($RawType -eq 'Newtonsoft.Json.Linq.JValue') {
                $Raw = $Raw.Value
            }

            if ($Raw -is [System.Collections.IList] -and $Raw -isnot [string] -and $Raw -isnot [System.Collections.IDictionary]) {
                $List = @($Raw)
                if ($List.Count -eq 0) { continue }
                $Raw = $List[0]
                if ($null -ne $Raw -and $Raw.GetType().FullName -eq 'Newtonsoft.Json.Linq.JValue') {
                    $Raw = $Raw.Value
                }
            }

            if ($null -eq $Raw) { continue }
            $Text = [string]$Raw
            if (-not [string]::IsNullOrWhiteSpace($Text)) {
                return $Text.Trim()
            }
        }
    }

    return $null
}
