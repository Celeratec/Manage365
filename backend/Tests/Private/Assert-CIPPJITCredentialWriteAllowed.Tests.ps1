# The 'Alert Engine' header string is user-controllable (audit-alert cippcommand parameters, stored
# scheduled-task parameters), so it must never open the JIT credential-write gate on its own.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPJITAdminAllowedRoles { param($Headers) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Assert-CIPPJITCredentialWriteAllowed.ps1')
}

Describe 'Assert-CIPPJITCredentialWriteAllowed Alert Engine sentinel' {
    BeforeEach {
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $false } }
    }

    It 'refuses the bare Alert Engine header string' {
        { Assert-CIPPJITCredentialWriteAllowed -Headers 'Alert Engine' -Action 'Password reset' } |
            Should -Throw -ExpectedMessage 'Password reset requires caller identity headers.'
    }

    It 'allows the built-in Alert Engine path that sets -AllowAlertEngine with the sentinel' {
        { Assert-CIPPJITCredentialWriteAllowed -Headers 'Alert Engine' -Action 'Password reset' -AllowAlertEngine } | Should -Not -Throw
        Should -Invoke Get-CIPPJITAdminAllowedRoles -Times 0
    }

    It 'does not let -AllowAlertEngine skip the JIT check for a real caller' {
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true } }
        $Headers = @{ 'x-ms-client-principal' = 'blob'; 'x-ms-client-principal-name' = 'capped@contoso.com' }
        { Assert-CIPPJITCredentialWriteAllowed -Headers $Headers -Action 'MFA reset' -AllowAlertEngine } |
            Should -Throw -ExpectedMessage 'MFA reset is not permitted for callers restricted by a JIT Role Template.'
    }

    It 'refuses -AllowAlertEngine without the sentinel and without identity' {
        { Assert-CIPPJITCredentialWriteAllowed -Headers $null -Action 'Password reset' -AllowAlertEngine } |
            Should -Throw -ExpectedMessage 'Password reset requires caller identity headers.'
    }
}
