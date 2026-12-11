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

    # Empty hashtables are truthy in PowerShell; require an actual principal blob.
    if (-not $Headers -or [string]::IsNullOrWhiteSpace([string]$Headers.'x-ms-client-principal')) {
        return
    }

    $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
    if (($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) -or $AllowedRoles.Restricted) {
        throw "$Action is not permitted for callers restricted by a JIT Role Template."
    }
}
