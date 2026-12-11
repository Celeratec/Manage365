function Assert-CIPPJITCredentialWriteAllowed {
    <#
    .SYNOPSIS
    Refuse credential writes for callers restricted by a JIT Role Template.

    .DESCRIPTION
    Password reset, Edit User password, Temporary Access Pass and MFA reset can take over a
    privileged account. When request headers identify a caller, refuse if that caller is
    unresolved or restricted by a JIT Role Template. Headerless scheduled jobs are the
    explicit trusted exemption and skip this check.

    .PARAMETER Headers
    Request headers containing the caller principal. When absent, the check is skipped.

    .PARAMETER Action
    Short label for the refusal message (e.g. 'Password reset', 'Temporary Access Pass creation').
    #>
    [CmdletBinding()]
    param(
        $Headers,
        [string]$Action = 'Credential write'
    )

    # Trusted automation (BEC Alert Engine) passes a string sentinel, not EasyAuth headers.
    if ($Headers -is [string] -and $Headers -eq 'Alert Engine') {
        return
    }

    # Fail closed without caller identity — including scheduled tasks that dropped the principal.
    # API clients authenticate via GUID principal-name without an x-ms-client-principal blob.
    $ApiClientGuid = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    $HasPrincipalBlob = $Headers -and -not [string]::IsNullOrWhiteSpace([string]$Headers.'x-ms-client-principal')
    $HasApiClientName = $Headers -and ("$($Headers.'x-ms-client-principal-name')" -match $ApiClientGuid)
    if (-not $HasPrincipalBlob -and -not $HasApiClientName) {
        throw "$Action requires caller identity headers."
    }

    $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
    if (($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) -or $AllowedRoles.Restricted) {
        throw "$Action is not permitted for callers restricted by a JIT Role Template."
    }
}
