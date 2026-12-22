BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }
    function Get-NormalizedError { param($Message) $Message }
    function New-GraphGetRequest { param($Uri, $tenantid) [pscustomobject]@{ id = 'user-1' } }
    function New-GraphPOSTRequest { param($uri, $tenantid, $body, $type) }
    function Get-CIPPJITAdminAllowedRoles { param($Headers) [pscustomobject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @() } }
    function Get-CIPPJITAdminApprovalRequirement { param($Roles, $TenantFilter) }
    function Add-CIPPScheduledTask { param($Task, $hidden) }

    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecRoleAssignment.ps1' | Select-Object -First 1).FullName

    function New-Request {
        param(
            [string]$Action = 'Add',
            [object]$Roles = @([pscustomobject]@{ value = '62e90394-69f5-4237-9190-012177145e10'; label = 'Global Administrator' })
        )
        [pscustomobject]@{
            Params  = [pscustomobject]@{ CIPPEndpoint = 'ExecRoleAssignment' }
            Headers = @{ 'x-ms-client-principal' = 'e30=' }
            Body    = [pscustomobject]@{
                tenantFilter      = 'contoso.com'
                userId            = '11111111-1111-1111-1111-111111111111'
                userPrincipalName = 'user@contoso.com'
                displayName       = 'User'
                action            = $Action
                roles             = $Roles
                reason            = 'test'
            }
        }
    }
}

Describe 'Invoke-ExecRoleAssignment JIT guards' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = 'user-1' } }
        Mock New-GraphPOSTRequest { }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @() } }
        Mock Get-CIPPJITAdminApprovalRequirement { $null }
    }

    It 'returns 403 when the role is outside the JIT Role Template allow-list' {
        Mock Get-CIPPJITAdminAllowedRoles {
            [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @('fe930be7-5e62-47db-91af-98c3a49a38b1') }
        }
        $Response = Invoke-ExecRoleAssignment -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 403
        Should -Invoke New-GraphPOSTRequest -Times 0
    }

    It 'returns 403 when JIT approval is required' {
        Mock Get-CIPPJITAdminApprovalRequirement {
            [pscustomobject]@{ RequiredApprovals = 1; ApproverRoles = @('admin') }
        }
        $Response = Invoke-ExecRoleAssignment -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 403
        Should -Invoke New-GraphPOSTRequest -Times 0
    }

    It 'allows Add when the template permits the role and no approval is required' {
        $Response = Invoke-ExecRoleAssignment -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-GraphPOSTRequest -Times 1
    }

    It 'does not apply the allow-list or approval gate on Remove' {
        Mock Get-CIPPJITAdminAllowedRoles {
            [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @('fe930be7-5e62-47db-91af-98c3a49a38b1') }
        }
        Mock Get-CIPPJITAdminApprovalRequirement {
            [pscustomobject]@{ RequiredApprovals = 1; ApproverRoles = @('admin') }
        }
        $Response = Invoke-ExecRoleAssignment -Request (New-Request -Action 'Remove') -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-GraphPOSTRequest -Times 1
    }

    It 'returns 403 when the calling principal cannot be resolved' {
        Mock Get-CIPPJITAdminAllowedRoles {
            [pscustomobject]@{ Resolved = $false; Restricted = $true; AllowedRoleIds = @() }
        }
        $Response = Invoke-ExecRoleAssignment -Request (New-Request) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 403
        Should -Invoke New-GraphPOSTRequest -Times 0
    }

    It 'returns 400 when action is an array that would skip the JIT -in check' {
        Mock Get-CIPPJITAdminAllowedRoles {
            [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @('fe930be7-5e62-47db-91af-98c3a49a38b1') }
        }
        $Response = Invoke-ExecRoleAssignment -Request (New-Request -Action @('Add', 'Noop')) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphPOSTRequest -Times 0
        Should -Invoke Get-CIPPJITAdminAllowedRoles -Times 0
    }

    It 'returns 400 for an unknown action string' {
        $Response = Invoke-ExecRoleAssignment -Request (New-Request -Action 'Elevate') -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        Should -Invoke New-GraphPOSTRequest -Times 0
    }
}
