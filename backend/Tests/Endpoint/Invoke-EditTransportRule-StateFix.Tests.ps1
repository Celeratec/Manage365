BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
        [object]$ContentType
    }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = "$Exception" } }
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox) }
    function Add-CIPPGuardedWriteAudit {
        param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result, $SecretValues)
        return 'audit-1'
    }
    function Get-CIPPFeatureFlag { param($Id) [pscustomobject]@{ Id = $Id; Enabled = $script:GuardedFlagEnabled } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPTransportRuleGuardedMode.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedTenantWritesEnabled.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Get-CIPPTransportRuleProjection.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/ConvertTo-CIPPTransportRuleGuardedFields.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPTransportRuleApplyToAll.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')

    $Using = "using namespace System.Net`n"
    . ([ScriptBlock]::Create($Using + (Get-Content -LiteralPath (Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/Transport/Invoke-EditTransportRule.ps1') -Raw)))

    $script:GuardedFlagEnabled = $true
    $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
}

Describe 'Invoke-EditTransportRule state normalization fixes' {
    BeforeEach {
        $script:GuardedFlagEnabled = $true
        $script:ExoCalls = [System.Collections.Generic.List[object]]::new()
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ 
                    Name = 'Example Rule'
                    Guid = '11111111-1111-1111-1111-111111111111'
                    Identity = '11111111-1111-1111-1111-111111111111'
                    Priority = 0
                    State = if ($script:ExoCalls.Count -gt 1 -and $script:ExoCalls[0].cmdlet -eq 'Enable-TransportRule') { 'Enabled' } 
                            elseif ($script:ExoCalls.Count -gt 1 -and $script:ExoCalls[0].cmdlet -eq 'Disable-TransportRule') { 'Disabled' } 
                            else { 'Enabled' }
                    Mode = 'Audit'
                    RuleErrorAction = 'Ignore'
                    StopRuleProcessing = $false
                }
            }
        }
        Mock Add-CIPPGuardedWriteAudit { return 'audit-edit' }
    }

    It 'accepts lowercase "enable" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Enabled'
        $Response.Body.State | Should -Be 'Enabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts uppercase "ENABLE" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'ENABLE' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Enabled'
        $Response.Body.State | Should -Be 'Enabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts mixed case "EnAbLe" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'EnAbLe' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Enabled'
        $Response.Body.State | Should -Be 'Enabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'accepts lowercase "enabled" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enabled' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Enabled'
        $Response.Body.State | Should -Be 'Enabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts uppercase "ENABLED" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'ENABLED' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Enabled'
        $Response.Body.State | Should -Be 'Enabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts lowercase "disable" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'disable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Disabled'
        $Response.Body.State | Should -Be 'Disabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts uppercase "DISABLE" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'DISABLE' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Disabled'
        $Response.Body.State | Should -Be 'Disabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts lowercase "disabled" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'disabled' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Disabled'
        $Response.Body.State | Should -Be 'Disabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'accepts uppercase "DISABLED" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'DISABLED' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'Set transport rule.*to Disabled'
        $Response.Body.State | Should -Be 'Disabled'
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
        $script:ExoCalls[1].Cmdlet | Should -Be 'Get-TransportRule'
    }

    It 'rejects invalid state "invalid" with 400' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'invalid' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Invalid state value'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'rejects empty state with 400' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = '' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Invalid state value'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'rejects null state with 400' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = $null }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Invalid state value'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'returns state confirmation when re-read succeeds' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.State | Should -Not -BeNullOrEmpty
        $Response.Body.State | Should -Be 'Enabled'
        $Response.Body.Results | Should -Match 'Resulting state: Enabled'
    }

    It 'handles re-read failure gracefully' {
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule') {
                throw 'Simulated re-read failure'
            }
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Results | Should -Match 'State could not be confirmed'
        $Response.Body.State | Should -BeNullOrEmpty
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'ticket-tracked variant with Enable works' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Enable'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test enable'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
    }

    It 'ticket-tracked variant with Enabled works' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Enabled'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test enabled'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.WhatIfPlan[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'ticket-tracked variant with Disable works' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Disable'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test disable'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.WhatIfPlan[0].Cmdlet | Should -Be 'Disable-TransportRule'
    }

    It 'ticket-tracked variant with Disabled works' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Disabled'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test disabled'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        $Response.Body.WhatIfPlan[0].Cmdlet | Should -Be 'Disable-TransportRule'
    }
}
