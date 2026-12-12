function Assert-CIPPJITCredentialWriteAllowed {
    <#
    .SYNOPSIS
    Refuse credential writes for callers restricted by a JIT Role Template.

    .DESCRIPTION
    Password reset, Edit User password, Temporary Access Pass and MFA reset can take over a
    privileged account. When request headers identify a caller, refuse if that caller is
    unresolved or restricted by a JIT Role Template. Calls without caller identity are refused,
    except the built-in BEC Alert Engine containment, which passes -AllowAlertEngine together
    with the 'Alert Engine' header sentinel.

    .PARAMETER Headers
    Request headers containing the caller principal.

    .PARAMETER Action
    Short label for the refusal message (e.g. 'Password reset', 'Temporary Access Pass creation').

    .PARAMETER AllowAlertEngine
    Set only by the built-in BEC containment paths (audit-log 'becremediate', NewRiskyUsers
    auto-containment). The 'Alert Engine' header string alone is not trusted: alert rules and stored
    task parameters can supply any Headers value, and the scheduler and rule dispatcher strip this switch.
    #>
    [CmdletBinding()]
    param(
        $Headers,
        [string]$Action = 'Credential write',
        [switch]$AllowAlertEngine
    )

    if ($AllowAlertEngine -and $Headers -is [string] -and $Headers -eq 'Alert Engine') {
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
