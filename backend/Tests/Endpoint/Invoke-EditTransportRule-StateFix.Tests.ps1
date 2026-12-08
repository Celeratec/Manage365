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
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Merge-CIPPTransportRuleGuardedRequestBody.ps1')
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

    It 'rejects unanchored state value like "xenable"' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'xenable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Invalid state value'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'rejects unanchored state value like "enabledx"' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enabledx' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'Invalid state value'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'accepts state with trailing newline (trimmed)' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = "enable`n" }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'accepts state with leading whitespace (trimmed)' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = ' enable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'does not echo raw state value in 400 error' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'VeryLongInvalidStateValueThatShouldNotBeEchoedInFullInTheErrorMessage' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Not -Match 'VeryLongInvalidStateValueThatShouldNotBeEchoedInFullInTheErrorMessage'
    }

    It 'returns Status=Failed on state mismatch' {
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Enable-TransportRule') {
                return $null
            }
            if ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ State = 'Disabled' }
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
        $Response.Body.Status | Should -Be 'Failed'
        $Response.Body.Results | Should -Match 'mismatch'
        $Response.Body.State | Should -Be 'Disabled'
    }

    It 'ticket-tracked variant rejects invalid state with 400' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'InvalidState'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test invalid'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'State must be'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'ticket-tracked dry-run calls audit with DryRun=true' {
        Mock Add-CIPPGuardedWriteAudit { return 'audit-dryrun' }
        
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
                reason       = 'test dry run'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -ParameterFilter { $DryRun -eq $true -and $Result -eq 'DryRun' }
    }

    It 'ticket-tracked write (dryRun=false) runs correct cmdlet and audits success' {
        Mock Add-CIPPGuardedWriteAudit { return 'audit-write' }
        Mock Test-CIPPGuardedWriteRequest {
            return [pscustomobject]@{ Ok = $true; Tenant = 'contoso.onmicrosoft.com'; Ticket = '1234567'; Caller = 'test@example.com'; WhatIf = $false }
        }
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule' -and $script:ExoCalls.Count -eq 1) {
                return [pscustomobject]@{ State = 'Enabled'; Name = 'Example'; Guid = '11111111-1111-1111-1111-111111111111'; Identity = '11111111-1111-1111-1111-111111111111' }
            } elseif ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ State = 'Disabled'; Name = 'Example'; Guid = '11111111-1111-1111-1111-111111111111'; Identity = '11111111-1111-1111-1111-111111111111' }
            }
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Disable'
                ticketNumber = '1234567'
                dryRun       = $false
                reason       = 'test real write'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Success'
        $Response.Body.After.State | Should -Be 'Disabled'
        $script:ExoCalls | Where-Object { $_.Cmdlet -eq 'Disable-TransportRule' } | Should -Not -BeNullOrEmpty
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -ParameterFilter { $DryRun -eq $false -and $Result -eq 'Success' -and $null -ne $Before -and $null -ne $After }
    }

    It 'ticket-tracked write audits failure on exception' {
        Mock Add-CIPPGuardedWriteAudit { return 'audit-fail' }
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ State = 'Enabled'; Name = 'Example'; Guid = '11111111-1111-1111-1111-111111111111'; Identity = '11111111-1111-1111-1111-111111111111' }
            }
            throw 'Simulated Exchange failure'
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Enable'
                ticketNumber = '1234567'
                dryRun       = $false
                reason       = 'test failure'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -ParameterFilter { $DryRun -eq $false -and $Result -match 'Simulated' }
    }

    It 'ticket gate failure returns 400 with gate message' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Enable'
                ticketNumber = '123'
                dryRun       = $false
                reason       = 'test gate'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'ticketNumber'
        $Response.Body.Status | Should -Be 'Failed'
        $script:ExoCalls.Count | Should -Be 0
    }

    It 'ticket-tracked after-state mismatch returns Status=Failed' {
        Mock Add-CIPPGuardedWriteAudit { return 'audit-mismatch' }
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule' -and $script:ExoCalls.Count -eq 1) {
                return [pscustomobject]@{ State = 'Disabled'; Name = 'Example'; Guid = '11111111-1111-1111-1111-111111111111'; Identity = '11111111-1111-1111-1111-111111111111' }
            } elseif ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ State = 'Disabled'; Name = 'Example'; Guid = '11111111-1111-1111-1111-111111111111'; Identity = '11111111-1111-1111-1111-111111111111' }
            }
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '11111111-1111-1111-1111-111111111111'
                state        = 'Enable'
                ticketNumber = '1234567'
                dryRun       = $false
                reason       = 'test mismatch'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'Failed'
        $Response.Body.Results | Should -Match 'mismatch'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1
    }

    It 'ticket-tracked rule-not-found returns 400' {
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Get-TransportRule') {
                return $null
            }
        }
        Mock Add-CIPPGuardedWriteAudit { return 'audit-notfound' }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = $null
            Body    = [pscustomobject]@{
                tenantFilter = 'contoso.onmicrosoft.com'
                guid         = '99999999-9999-9999-9999-999999999999'
                state        = 'Enable'
                ticketNumber = '1234567'
                dryRun       = $true
                reason       = 'test not found'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 400
        $Response.Body.Results | Should -Match 'not found'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1
    }

    It 'query-to-body merge copies ticket fields' {
        Mock Add-CIPPGuardedWriteAudit { return 'audit-merge' }
        Mock Test-CIPPGuardedWriteRequest {
            return [pscustomobject]@{ Ok = $true; Tenant = 'contoso.onmicrosoft.com'; Ticket = '1234567'; Caller = 'test@example.com'; WhatIf = $true }
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ 
                tenantFilter = 'contoso.onmicrosoft.com'
                guid = '11111111-1111-1111-1111-111111111111'
                state = 'Enable'
                ticketNumber = '1234567'
                dryRun = 'true'
            }
            Body    = [pscustomobject]@{
                guid = '11111111-1111-1111-1111-111111111111'
                state = 'Enable'
            }
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $Response.Body.Status | Should -Be 'DryRun'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1
    }

    It 'accepts string "true" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'true' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'accepts string "false" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'false' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
    }

    It 'accepts string "1" and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = '1' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'accepts string "0" and runs Disable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = '0' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Disable-TransportRule'
    }

    It 'accepts {value=Enabled} object and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = @{value='Enabled'} }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'accepts " enabled " with whitespace and runs Enable-TransportRule' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = ' enabled ' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        $script:ExoCalls[0].Cmdlet | Should -Be 'Enable-TransportRule'
    }

    It 'write failure returns 500 with error message in body' {
        Mock New-ExoRequest {
            $script:ExoCalls.Add([pscustomobject]@{ cmdlet = $cmdlet; cmdParams = $cmdParams }) | Out-Null
            if ($cmdlet -eq 'Enable-TransportRule') {
                throw 'Simulated Exchange write failure'
            }
            if ($cmdlet -eq 'Get-TransportRule') {
                return [pscustomobject]@{ State = 'Disabled' }
            }
        }
        
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'EditTransportRule' }
            Headers = @{}
            Query   = @{ tenantFilter = 'contoso.onmicrosoft.com'; guid = '11111111-1111-1111-1111-111111111111'; state = 'enable' }
            Body    = $null
        }
        $Response = Invoke-EditTransportRule -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        $Response.Body | Should -Not -BeNullOrEmpty
        $Response.Body.Results | Should -Match 'Simulated Exchange write failure'
    }
}
