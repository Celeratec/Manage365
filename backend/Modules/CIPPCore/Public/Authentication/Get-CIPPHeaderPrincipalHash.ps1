function Get-CIPPHeaderPrincipalHash {
    <#
    .SYNOPSIS
    Fingerprint of the caller identity carried in request headers.
    .DESCRIPTION
    Hashes the EasyAuth principal blob and principal name so a scheduled task can record who created
    it, and the command it runs can confirm the Headers replayed from the task parameters were not
    altered. Returns $null when the headers carry no identity.
    .FUNCTIONALITY
    Internal
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param($Headers)

    if (-not $Headers) { return $null }
    $Blob = [string]$Headers.'x-ms-client-principal'
    $Name = [string]$Headers.'x-ms-client-principal-name'
    if ([string]::IsNullOrWhiteSpace($Blob) -and [string]::IsNullOrWhiteSpace($Name)) { return $null }

    $Bytes = [System.Text.Encoding]::UTF8.GetBytes("$Blob|$Name")
    return [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($Bytes))
}
