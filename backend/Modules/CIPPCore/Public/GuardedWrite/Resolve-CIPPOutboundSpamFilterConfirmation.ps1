function Resolve-CIPPOutboundSpamFilterConfirmation {
    <#
    .SYNOPSIS
        Combines the query string and body values of an outbound spam filter confirmation flag.
    .DESCRIPTION
        Fails closed. The result is true only when at least one side is true and every side that
        was supplied is true. An invalid value on either side is returned unchanged so the endpoint
        can reject it. Returns $null when neither side is supplied.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [AllowEmptyCollection()]
        $QueryValue,

        [AllowNull()]
        [AllowEmptyString()]
        [AllowEmptyCollection()]
        $BodyValue
    )

    $Supplied = $false
    $Confirmed = $true
    foreach ($Value in @($QueryValue, $BodyValue)) {
        if ($null -eq $Value) { continue }
        # Craft and Newtonsoft can leave a JValue here when the body is still a JObject.
        if ($Value.GetType().FullName -eq 'Newtonsoft.Json.Linq.JValue') {
            $Value = $Value.Value
            if ($null -eq $Value) { continue }
        }
        $Supplied = $true
        if ($Value -isnot [string] -and $Value -isnot [valuetype]) {
            return 'invalid'
        }
        $Text = "$Value"
        if ($Text -ne '' -and $Text -notin @('true', 'false', '1', '0')) {
            return $Text
        }
        if ($Text -notin @('true', '1')) { $Confirmed = $false }
    }

    if (-not $Supplied) { return $null }
    return $Confirmed
}
