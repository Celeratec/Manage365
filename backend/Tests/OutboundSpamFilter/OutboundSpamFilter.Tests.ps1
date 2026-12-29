BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $ModulePath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/OutboundSpamFilter'
    $ValidatorPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Validators'
    
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
        [object]$Headers
    }
    
    $TypeAccelerators = [System.Management.Automation.PSTypeName].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    
    function New-ExoRequest { param($tenantid, $cmdlet, $cmdParams, $useSystemMailbox) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $sev, $LogData) }
    function Get-NormalizedError { param($Message) }
    function Get-CippException { param($Exception) }
    function Get-Tenants { [CmdletBinding()]param([switch]$IncludeErrors) }
    function Test-CippAccess { param($Request, [switch]$TenantList) }
    function Get-CippBulkStatusCode { param($Total, $Failed) }
    function Get-CIPPFeatureFlag { param($Id) }
    function Test-CIPPGuardedTenantWritesEnabled { }
    function Test-CIPPGuardedWriteRequest { param($Request, [switch]$IsWrite, [switch]$DefaultDryRun) }
    function Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result) }
    function Test-CIPPOutboundSpamFilterInput { param($Identity, $RecipientLimitExternalPerHour, $RecipientLimitInternalPerHour, $RecipientLimitPerDay, $Priority, $From, $SenderDomainIs, $FromMemberOf) }
    
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/ConvertTo-CIPPOutboundSpamFilterRequest.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Private/ConvertTo-CIPPOutboundSpamFilterHashtable.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/New-CIPPOutboundSpamFilterGuardedRequest.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Resolve-CIPPOutboundSpamFilterConfirmation.ps1')
    . (Join-Path $ValidatorPath 'Test-CIPPOutboundSpamFilterInput.ps1')
    $script:RealOutboundSpamFilterInput = ${function:Test-CIPPOutboundSpamFilterInput}
    . (Join-Path $ModulePath 'Invoke-ListOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-AddOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-EditOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-RemoveOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-ToggleOutboundSpamFilterRule.ps1')
    
    Mock Get-CIPPFeatureFlag { [PSCustomObject]@{ Enabled = $true } }
    Mock Test-CIPPGuardedTenantWritesEnabled { $true }
    Mock Test-CIPPGuardedWriteRequest {
        $IsDryRun = $false
        if ($Request.Body.dryRun -ne $null) {
            $IsDryRun = "$($Request.Body.dryRun)" -in @('true', 'True', '1')
        }
        [PSCustomObject]@{
            Ok = $true
            Tenant = $Request.Body.tenantFilter ?? 'tenant.onmicrosoft.com'
            Ticket = '123456'
            Caller = 'test@example.com'
            WhatIf = $IsDryRun
            StatusCode = 200
        }
    }
    Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
    Mock Test-CIPPOutboundSpamFilterInput { [PSCustomObject]@{ Ok = $true } }
    Mock Get-Tenants { @() }
    Mock Test-CippAccess { param($Request, [switch]$TenantList) if ($TenantList) { 'AllTenants' } }
}

Describe 'Invoke-AddOutboundSpamFilter' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
    }
    It 'rejects creation without Name parameter' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
                From = @('user@domain.com')
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'Name is required'
    }

    It 'requires at least one scope parameter' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'At least one rule scope parameter'
    }

    It 'validates AutoForwardingMode values' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'Invalid'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'AutoForwardingMode must be'
    }

    It 'validates ActionWhenThresholdReached values' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                ActionWhenThresholdReached = 'Invalid'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'ActionWhenThresholdReached must be'
    }

    It 'cleans up orphaned policy when rule creation fails' {
        Mock New-ExoRequest {
            [PSCustomObject]@{ Identity = 'TestPolicy'; Guid = '12345'; Name = 'TestPolicy' }
        } -ParameterFilter { $cmdlet -eq 'New-HostedOutboundSpamFilterPolicy' }
        
        Mock New-ExoRequest {
            throw 'Rule creation failed'
        } -ParameterFilter { $cmdlet -eq 'New-HostedOutboundSpamFilterRule' }
        
        Mock New-ExoRequest {
            $null
        } -ParameterFilter { $cmdlet -eq 'Remove-HostedOutboundSpamFilterPolicy' }

        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 207
        $Result.Body.Results[0] | Should -Match 'successfully removed orphaned policy'
    }

    It 'creates policy and rule successfully' {
        Mock New-ExoRequest {
            [PSCustomObject]@{ 
                Identity = 'TestPolicy'
                Guid = '12345-67890'
                Name = 'TestPolicy'
            }
        } -ParameterFilter { $cmdlet -eq 'New-HostedOutboundSpamFilterPolicy' }
        
        Mock New-ExoRequest {
            [PSCustomObject]@{ 
                Identity = 'TestPolicy'
                Guid = 'abcde-fghij'
                Name = 'TestPolicy'
            }
        } -ParameterFilter { $cmdlet -eq 'New-HostedOutboundSpamFilterRule' }

        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'On'
                allowExternalForwarding = $true
                From = @('user@domain.com')
                Priority = 0
                Enabled = $true
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Successfully created'
        $Result.Body.Results[0] | Should -Match 'GUID: 12345-67890'
        $Result.Body.Results[0] | Should -Match 'GUID: abcde-fghij'
    }
}

Describe 'Invoke-EditOutboundSpamFilter' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
    }
    
    It 'rejects editing Default policy without allowDefault flag' {
        Mock New-ExoRequest {
            return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'Default'
                AutoForwardingMode = 'On'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 403
        $Result.Body.Results | Should -Match 'Default.*requires explicit confirmation'
    }

    It 'allows editing Default policy with allowDefault flag' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
            }
            return $null
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'Default'
                AutoForwardingMode = 'On'
                allowDefault = $true
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
    }

    It 'performs dry run without making changes' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy') {
                throw 'Should not call Set during dry run'
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
                dryRun = $true
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.WhatIfPlan.Count | Should -BeGreaterThan 0
        $Result.Body.Results | Should -Match 'Dry run completed'
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy' } -Times 0
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterRule' } -Times 0
    }

    It 'rejects request with no parameters to update' {
        Mock New-ExoRequest {
            return @{ Identity = 'TestPolicy'; IsDefault = $false }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'No valid parameters'
    }
}

Describe 'Invoke-RemoveOutboundSpamFilter' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
    }
    
    It 'refuses to remove Default policy' {
        Mock New-ExoRequest {
            return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'Default'
            }
        }
        
        $Result = Invoke-RemoveOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 403
        $Result.Body.Results | Should -Match 'Default.*cannot be removed'
    }

    It 'performs dry run without making changes' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @(@{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' })
            }
            if ($cmdlet -eq 'Remove-HostedOutboundSpamFilterRule' -or $cmdlet -eq 'Remove-HostedOutboundSpamFilterPolicy') {
                throw 'Should not call Remove during dry run'
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                dryRun = $true
            }
        }
        
        $Result = Invoke-RemoveOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.WhatIfPlan.Count | Should -BeGreaterThan 0
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Remove-HostedOutboundSpamFilterRule' } -Times 0
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Remove-HostedOutboundSpamFilterPolicy' } -Times 0
    }

    It 'removes rule before policy' {
        $script:CallOrder = @()
        
        Mock New-ExoRequest {
            @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
        } -ParameterFilter { $cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy' }
        
        Mock New-ExoRequest {
            @(@{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' })
        } -ParameterFilter { $cmdlet -eq 'Get-HostedOutboundSpamFilterRule' }
        
        Mock New-ExoRequest {
            $script:CallOrder += $cmdlet
            $null
        } -ParameterFilter { $cmdlet -in @('Remove-HostedOutboundSpamFilterRule', 'Remove-HostedOutboundSpamFilterPolicy') }

        $Request = @{
            Params = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
            }
        }
        
        $Result = Invoke-RemoveOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $script:CallOrder[0] | Should -Be 'Remove-HostedOutboundSpamFilterRule'
        $script:CallOrder[1] | Should -Be 'Remove-HostedOutboundSpamFilterPolicy'
    }
}

Describe 'Invoke-ToggleOutboundSpamFilterRule' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
    }
    
    It 'requires ruleIdentity parameter' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                state = 'enable'
            }
        }
        
        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'ruleIdentity is required'
    }

    It 'validates state parameter' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                state = 'invalid'
            }
        }
        
        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'state must be either'
    }

    It 'protects Default policy rules from disable without allowDefault' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'Default' }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'Default'; IsDefault = $true }
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                state = 'disable'
            }
        }
        
        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 403
        $Result.Body.Results | Should -Match 'Default.*requires explicit confirmation'
    }

    It 'performs dry run without making changes' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' }
            }
            if ($cmdlet -in @('Enable-HostedOutboundSpamFilterRule', 'Disable-HostedOutboundSpamFilterRule')) {
                throw 'Should not call Enable/Disable during dry run'
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                state = 'enable'
                dryRun = $true
            }
        }
        
        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.WhatIfPlan[0].Cmdlet | Should -Be 'Enable-HostedOutboundSpamFilterRule'
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Enable-HostedOutboundSpamFilterRule' } -Times 0
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Disable-HostedOutboundSpamFilterRule' } -Times 0
    }
}

Describe 'Invoke-EditOutboundSpamFilter - Enum Validation' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
        }
    }

    It 'rejects invalid AutoForwardingMode enum value' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Invalid'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'AutoForwardingMode must be'
    }

    It 'rejects invalid ActionWhenThresholdReached enum value' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                ActionWhenThresholdReached = 'Invalid'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'ActionWhenThresholdReached must be'
    }
}

Describe 'Invoke-AddOutboundSpamFilter - AnyTenant/Tenant Narrowing' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-Tenants {
            @(
                @{ defaultDomainName = 'tenant1.onmicrosoft.com'; customerId = '11111111-1111-1111-1111-111111111111' }
                @{ defaultDomainName = 'tenant2.onmicrosoft.com'; customerId = '22222222-2222-2222-2222-222222222222' }
                @{ defaultDomainName = 'tenant3.onmicrosoft.com'; customerId = '33333333-3333-3333-3333-333333333333' }
            )
        }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'New-HostedOutboundSpamFilterPolicy') {
                return [PSCustomObject]@{ Identity = 'TestPolicy'; Guid = '12345-67890'; Name = $cmdParams.Name }
            }
            if ($cmdlet -eq 'New-HostedOutboundSpamFilterRule') {
                return [PSCustomObject]@{ Identity = 'TestRule'; Guid = 'abcde-fghij'; Name = $cmdParams.Name }
            }
        }
    }

    It 'narrows tenant list when Test-CippAccess returns restricted list' {
        Mock Test-CippAccess {
            param($Request, [switch]$TenantList)
            if ($TenantList) {
                return @('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222')
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'Off'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com', 'tenant2.onmicrosoft.com', 'tenant3.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        Should -Invoke New-ExoRequest -ParameterFilter { $tenantid -eq 'tenant3.onmicrosoft.com' } -Times 0
        Should -Invoke New-ExoRequest -ParameterFilter { $tenantid -eq 'tenant1.onmicrosoft.com' } -Times 2
        Should -Invoke New-ExoRequest -ParameterFilter { $tenantid -eq 'tenant2.onmicrosoft.com' } -Times 2
    }
}

Describe 'Success Logging' {
    BeforeEach {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy') {
                return $null
            }
        }
    }

    It 'logs success message on successful edit' {
        Mock Write-LogMessage { }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        Should -Invoke Write-LogMessage -ParameterFilter { $sev -eq 'Info' -and $message -match 'Updated outbound spam filter' } -Times 1
    }
}

Describe 'Resolved Identity Usage' {
    BeforeEach {
        Mock Write-LogMessage { }
    }

    It 'uses resolved policy identity for Edit write operation' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'ResolvedPolicyGuid123'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy') {
                $cmdParams.Identity | Should -Be 'ResolvedPolicyGuid123'
                return $null
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
    }
}

Describe 'ReadWrite Role Requirement' {
    It 'Invoke-AddOutboundSpamFilter requires Exchange.SpamFilter.ReadWrite role' {
        $FunctionPath = Join-Path $ModulePath 'Invoke-AddOutboundSpamFilter.ps1'
        $Content = Get-Content $FunctionPath -Raw
        $Content | Should -Match '\.ROLE\s+Exchange\.SpamFilter\.ReadWrite'
    }

    It 'Invoke-EditOutboundSpamFilter requires Exchange.SpamFilter.ReadWrite role' {
        $FunctionPath = Join-Path $ModulePath 'Invoke-EditOutboundSpamFilter.ps1'
        $Content = Get-Content $FunctionPath -Raw
        $Content | Should -Match '\.ROLE\s+Exchange\.SpamFilter\.ReadWrite'
    }

    It 'Invoke-RemoveOutboundSpamFilter requires Exchange.SpamFilter.ReadWrite role' {
        $FunctionPath = Join-Path $ModulePath 'Invoke-RemoveOutboundSpamFilter.ps1'
        $Content = Get-Content $FunctionPath -Raw
        $Content | Should -Match '\.ROLE\s+Exchange\.SpamFilter\.ReadWrite'
    }

    It 'Invoke-ToggleOutboundSpamFilterRule requires Exchange.SpamFilter.ReadWrite role' {
        $FunctionPath = Join-Path $ModulePath 'Invoke-ToggleOutboundSpamFilterRule.ps1'
        $Content = Get-Content $FunctionPath -Raw
        $Content | Should -Match '\.ROLE\s+Exchange\.SpamFilter\.ReadWrite'
    }
}

Describe 'Ticket Gate' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest { }
    }

    It 'rejects Edit request without ticket when ticket is required' {
        Mock Test-CIPPGuardedWriteRequest {
            [PSCustomObject]@{
                Ok = $false
                StatusCode = 400
                Message = 'Ticket number is required'
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'Ticket number is required'
        Should -Invoke New-ExoRequest -Times 0
    }
}

Describe 'Audit Row Written' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
        }
    }

    It 'writes audit on dry-run' {
        Mock Add-CIPPGuardedWriteAudit { 'audit-dry-run-123' }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
                dryRun = $true
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        Should -Invoke Add-CIPPGuardedWriteAudit -ParameterFilter { $DryRun -eq $true } -Times 1
        $Result.Body.AuditId | Should -Be 'audit-dry-run-123'
    }

    It 'writes audit on success' {
        Mock Add-CIPPGuardedWriteAudit { 'audit-success-456' }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                AutoForwardingMode = 'Off'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        Should -Invoke Add-CIPPGuardedWriteAudit -ParameterFilter { $DryRun -eq $false -and $Result -eq 'Success' } -Times 1
        $Result.Body.AuditId | Should -Be 'audit-success-456'
    }

    It 'writes audit on failure' {
        Mock Add-CIPPGuardedWriteAudit { 'audit-failure-789' }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                throw 'Policy not found'
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                policyIdentity = 'NonExistent'
                AutoForwardingMode = 'Off'
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1
        $Result.Body.AuditId | Should -Be 'audit-failure-789'
    }
}

Describe 'Scope Widening Protection' {
    BeforeEach {
        Mock Write-LogMessage { }
    }

    It 'blocks widening rule scope on policy with AutoForwardingMode On without confirm' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{
                    Identity = 'TestRule'
                    HostedOutboundSpamFilterPolicy = 'TestPolicy'
                    From = @('user1@domain.com')
                    SenderDomainIs = @()
                    FromMemberOf = @()
                }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{
                    Identity = 'TestPolicy'
                    AutoForwardingMode = 'On'
                    Name = 'TestPolicy'
                }
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                From = @('user1@domain.com', 'user2@domain.com')
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 403
        $Result.Body.Results | Should -Match 'Widening rule scope'
        $Result.Body.Results | Should -Match 'allowExternalForwarding'
    }

    It 'allows widening rule scope when allowExternalForwarding flag is set' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{
                    Identity = 'TestRule'
                    HostedOutboundSpamFilterPolicy = 'TestPolicy'
                    From = @('user1@domain.com')
                    SenderDomainIs = @()
                    FromMemberOf = @()
                }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{
                    Identity = 'TestPolicy'
                    AutoForwardingMode = 'On'
                    Name = 'TestPolicy'
                }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterRule') {
                return $null
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                From = @('user1@domain.com', 'user2@domain.com')
                allowExternalForwarding = $true
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
    }

    It 'allows narrowing rule scope without confirm flag' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{
                    Identity = 'TestRule'
                    HostedOutboundSpamFilterPolicy = 'TestPolicy'
                    From = @('user1@domain.com', 'user2@domain.com')
                    SenderDomainIs = @()
                    FromMemberOf = @()
                }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{
                    Identity = 'TestPolicy'
                    AutoForwardingMode = 'On'
                    Name = 'TestPolicy'
                }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterRule') {
                return $null
            }
        }

        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                From = @('user1@domain.com')
            }
        }
        
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
    }
}

Describe 'External Forwarding Confirmation' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock Test-CIPPGuardedTenantWritesEnabled { $true }
        Mock Test-CIPPGuardedWriteRequest {
            [PSCustomObject]@{
                Ok         = $true
                Tenant     = $Request.Body.tenantFilter ?? 'tenant1.onmicrosoft.com'
                Ticket     = '123456'
                Caller     = 'test@example.com'
                WhatIf     = $false
                StatusCode = 200
            }
        }
        Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
        Mock Test-CIPPOutboundSpamFilterInput { [PSCustomObject]@{ Ok = $true } }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-AcceptedDomain') {
                return @([PSCustomObject]@{ DomainName = 'tenant1.onmicrosoft.com' })
            }
            if ($cmdlet -eq 'New-HostedOutboundSpamFilterPolicy') {
                return [PSCustomObject]@{ Identity = 'TestPolicy'; Guid = '12345-67890'; Name = $cmdParams.Name }
            }
            if ($cmdlet -eq 'New-HostedOutboundSpamFilterRule') {
                return [PSCustomObject]@{ Identity = 'TestRule'; Guid = 'abcde-fghij'; Name = $cmdParams.Name }
            }
        }
    }

    It 'requires allowExternalForwarding for AutoForwardingMode On' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'On'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 207
        $Result.Body.Results[0] | Should -Match 'Explicit confirmation required via allowExternalForwarding'
        $Result.Body.Results[0] | Should -Match 'AutoForwardingMode'
    }

    It 'requires allowExternalForwarding for AutoForwardingMode Automatic' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'Automatic'
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 207
        $Result.Body.Results[0] | Should -Match 'Explicit confirmation required via allowExternalForwarding'
        $Result.Body.Results[0] | Should -Match 'AutoForwardingMode'
    }

    It 'allows creation with AutoForwardingMode On when allowExternalForwarding is true' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Body = @{
                Name = 'TestPolicy'
                AutoForwardingMode = 'On'
                allowExternalForwarding = $true
                From = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
            }
        }
        
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Successfully created'
    }
}

Describe 'Invoke-ListOutboundSpamFilter' {
    BeforeEach {
        Mock Get-NormalizedError { param($Message) return $Message }
    }
    
    It 'lists policies with joined rule information' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @(
                    @{ Name = 'Policy1'; Identity = 'Policy1'; Guid = '12345' }
                    @{ Name = 'Policy2'; Identity = 'Policy2'; Guid = '67890' }
                )
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @(
                    @{ Name = 'Rule1'; HostedOutboundSpamFilterPolicy = 'Policy1'; State = 'Enabled'; Enabled = $true; Priority = 0; Guid = 'abc' }
                    @{ Name = 'Rule2'; HostedOutboundSpamFilterPolicy = 'Policy2'; State = 'Disabled'; Enabled = $false; Priority = 1; Guid = 'def' }
                )
            }
        }

        $Request = @{
            Query = @{ tenantfilter = 'tenant1.onmicrosoft.com' }
        }
        
        $Result = Invoke-ListOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Count | Should -Be 2
        $Result.Body[0].RuleName | Should -Be 'Rule1'
        $Result.Body[0].RuleState | Should -Be 'Enabled'
        $Result.Body[1].RuleName | Should -Be 'Rule2'
        $Result.Body[1].RuleEnabled | Should -Be $false
    }

    It 'respects SkipCache parameter' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdParams.ContainsKey('SkipCache')) {
                return @(@{ Name = 'FreshPolicy'; SkipCache = $true })
            }
            return @(@{ Name = 'CachedPolicy' })
        }

        $Request = @{
            Query = @{ 
                tenantfilter = 'tenant1.onmicrosoft.com'
                SkipCache = 'true'
            }
        }
        
        $Result = Invoke-ListOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
    }
}

Describe 'OutboundSpamFilter tenant precedence (gate and Exchange use the same tenant)' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
        $script:GateTenant = $null
        # Stop after the gate: the assertion is on the tenant the gate authorises.
        Mock Test-CIPPGuardedWriteRequest {
            $script:GateTenant = $Request.Body.tenantFilter
            [PSCustomObject]@{ Ok = $false; StatusCode = [HttpStatusCode]::BadRequest; Message = 'stop' }
        }
    }

    It 'Remove: a body tenantFilter does not replace the query tenant' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query = @{ tenantFilter = 'tenant-query.onmicrosoft.com' }
            Body = @{ tenantFilter = 'tenant-body.onmicrosoft.com'; policyIdentity = 'TestPolicy' }
        }
        $null = Invoke-RemoveOutboundSpamFilter -Request $Request
        $script:GateTenant | Should -Be 'tenant-query.onmicrosoft.com'
    }

    It 'Edit: a body tenantFilter does not replace the query tenant' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query = @{ tenantFilter = 'tenant-query.onmicrosoft.com' }
            Body = @{ tenantFilter = 'tenant-body.onmicrosoft.com'; policyIdentity = 'TestPolicy' }
        }
        $null = Invoke-EditOutboundSpamFilter -Request $Request
        $script:GateTenant | Should -Be 'tenant-query.onmicrosoft.com'
    }

    It 'Toggle: a body tenantFilter does not replace the query tenant' {
        $Request = @{
            Params = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Query = @{ tenantFilter = 'tenant-query.onmicrosoft.com' }
            Body = @{ tenantFilter = 'tenant-body.onmicrosoft.com'; ruleIdentity = 'TestRule'; state = 'Enabled' }
        }
        $null = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $script:GateTenant | Should -Be 'tenant-query.onmicrosoft.com'
    }
}

Describe 'OutboundSpamFilter request body parsing (Hashtable and PSCustomObject)' {
    BeforeAll {
        $GuardedPath = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))) 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1'
        . $GuardedPath
        $script:RealGuardedWriteRequest = ${function:Test-CIPPGuardedWriteRequest}
    }

    BeforeEach {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:LastGateBody = $null
        Mock Write-LogMessage { }
        Mock Get-NormalizedError { param($Message) return $Message }
        Mock Get-CippException { param($Exception) return @{ NormalizedError = $Exception.Message } }
        Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
        Mock Test-CIPPOutboundSpamFilterInput { [PSCustomObject]@{ Ok = $true } }
        Mock Test-CIPPGuardedTenantWritesEnabled { $true }
        Mock Test-CIPPGuardedWriteRequest {
            param($Request, [switch]$IsWrite, [switch]$DefaultDryRun)
            $script:LastGateBody = $Request.Body
            return (& $script:RealGuardedWriteRequest -Request $Request -IsWrite:$IsWrite -DefaultDryRun:$DefaultDryRun)
        }
    }

    It 'EditOutboundSpamFilter dry-run accepts ConvertFrom-Json PSCustomObject body (repro ticketNumber 3285817)' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
            }
            if ($cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy') {
                throw 'Should not call Set during dry run'
            }
        }

        $JsonBody = '{"tenantFilter":"olumc.org","policyIdentity":"Default","AutoForwardingMode":"Off","allowDefault":true,"ticketNumber":"3285817","dryRun":true}'
        $Body = $JsonBody | ConvertFrom-Json
        $Body | Should -BeOfType ([PSCustomObject])
        ($Body -is [System.Collections.IDictionary]) | Should -BeFalse
        @($Body.PSObject.Properties.Name) | Should -Contain 'ticketNumber'

        $Request = @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }

        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.ticketNumber | Should -Be '3285817'
        $Result.Body.Results | Should -Match 'Dry run completed'
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
        $script:LastGateBody.dryRun | Should -Be $true
        Should -Invoke New-ExoRequest -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy' } -Times 0
    }

    It 'EditOutboundSpamFilter dry-run accepts Hashtable body with the same fields' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
            }
        }

        $Request = @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                tenantFilter       = 'olumc.org'
                policyIdentity     = 'Default'
                AutoForwardingMode = 'Off'
                allowDefault       = $true
                ticketNumber       = '3285817'
                dryRun             = $true
            }
        }

        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.ticketNumber | Should -Be '3285817'
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
    }

    It 'EditOutboundSpamFilter forwards ticketNumber and dryRun from Query when Body is PSCustomObject without them' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'Default'; IsDefault = $true; Name = 'Default' }
            }
        }

        $Body = '{"tenantFilter":"olumc.org","policyIdentity":"Default","AutoForwardingMode":"Off","allowDefault":true}' | ConvertFrom-Json
        $Request = @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ ticketNumber = '3285817'; dryRun = 'true' }
            Body    = $Body
        }

        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $Result.Body.ticketNumber | Should -Be '3285817'
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
        $script:LastGateBody.dryRun | Should -Be 'true'
    }

    It 'RemoveOutboundSpamFilter forwards ticketNumber from ConvertFrom-Json PSCustomObject body' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @()
            }
        }

        $Body = '{"tenantFilter":"tenant1.onmicrosoft.com","policyIdentity":"TestPolicy","ticketNumber":"3285817","dryRun":true}' | ConvertFrom-Json
        $Request = @{
            Params  = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }

        $Result = Invoke-RemoveOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
    }

    It 'RemoveOutboundSpamFilter forwards ticketNumber from Hashtable body' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') {
                return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' }
            }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @()
            }
        }

        $Request = @{
            Params  = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                tenantFilter   = 'tenant1.onmicrosoft.com'
                policyIdentity = 'TestPolicy'
                ticketNumber   = '3285817'
                dryRun         = $true
            }
        }

        $Result = Invoke-RemoveOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
    }

    It 'ToggleOutboundSpamFilterRule forwards ticketNumber from ConvertFrom-Json PSCustomObject body' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' }
            }
        }

        $Body = '{"tenantFilter":"tenant1.onmicrosoft.com","ruleIdentity":"TestRule","state":"enable","ticketNumber":"3285817","dryRun":true}' | ConvertFrom-Json
        $Request = @{
            Params  = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }

        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
    }

    It 'ToggleOutboundSpamFilterRule forwards ticketNumber from Hashtable body and Query fallback' {
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' }
            }
        }

        $Request = @{
            Params  = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Query   = @{ ticketNumber = '3285817'; dryRun = 'true' }
            Body    = @{
                tenantFilter = 'tenant1.onmicrosoft.com'
                ruleIdentity = 'TestRule'
                state        = 'enable'
            }
        }

        $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.DryRun | Should -Be $true
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
    }

    It 'AddOutboundSpamFilter forwards ticketNumber from ConvertFrom-Json PSCustomObject body' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock New-ExoRequest { return @() }

        $Body = '{"Name":"TestPolicy","From":["user@domain.com"],"selectedTenants":{"value":["tenant1.onmicrosoft.com"]},"ticketNumber":"3285817","dryRun":true}' | ConvertFrom-Json
        $Request = @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }

        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Dry run completed'
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
        $script:LastGateBody -is [System.Collections.IDictionary] | Should -BeTrue
        $script:LastGateBody.ContainsKey('selectedTenants') | Should -BeFalse
    }

    It 'AddOutboundSpamFilter forwards ticketNumber from Hashtable body' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock New-ExoRequest { return @() }

        $Request = @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                Name            = 'TestPolicy'
                From            = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
                ticketNumber    = '3285817'
                dryRun          = $true
            }
        }

        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Dry run completed'
        $script:LastGateBody.ticketNumber | Should -Be '3285817'
        $script:LastGateBody -is [System.Collections.IDictionary] | Should -BeTrue
        $script:LastGateBody.ContainsKey('selectedTenants') | Should -BeFalse
    }
}

Describe 'OutboundSpamFilter ticketNumber input' {
    BeforeAll {
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')
        $script:TicketGate = ${function:Test-CIPPGuardedWriteRequest}

        function New-TicketTestRequest {
            param($Endpoint, $TicketKey, $TicketValue, $Query)
            $Body = [ordered]@{
                tenantFilter       = 'tenant1.onmicrosoft.com'
                selectedTenants    = @(@{ label = 'Tenant'; value = 'tenant1.onmicrosoft.com' })
                Name               = 'TestPolicy'
                From               = 'user@domain.com'
                policyIdentity     = 'TestPolicy'
                ruleIdentity       = 'TestRule'
                state              = 'enable'
                AutoForwardingMode = 'Off'
                dryRun             = $true
            }
            if ($TicketKey) { $Body[$TicketKey] = $TicketValue }
            [pscustomobject]@{
                Params  = @{ CIPPEndpoint = $Endpoint }
                Headers = @{}
                Query   = if ($Query) { $Query } else { @{} }
                Body    = ($Body | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
            }
        }
    }

    BeforeEach {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        $script:TicketGateResult = $null
        Mock Write-LogMessage { }
        Mock Get-CippException { param($Exception) @{ NormalizedError = $Exception.Message } }
        Mock Test-CippAccess { 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 500 } }
        Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
        Mock Test-CIPPGuardedWriteRequest {
            param($Request, [switch]$IsWrite, [switch]$DefaultDryRun)
            $script:TicketGateResult = & $script:TicketGate -Request $Request -IsWrite:$IsWrite -DefaultDryRun:$DefaultDryRun
            $script:TicketGateResult
        }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') { return @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy' } }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') { return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = 'TestPolicy' } }
        }
    }

    Context '<Endpoint>' -ForEach @(
        @{ Endpoint = 'AddOutboundSpamFilter' }
        @{ Endpoint = 'EditOutboundSpamFilter' }
        @{ Endpoint = 'RemoveOutboundSpamFilter' }
        @{ Endpoint = 'ToggleOutboundSpamFilterRule' }
    ) {
        It 'accepts <Case>' -ForEach @(
            @{ Case = 'a string ticketNumber'; Key = 'ticketNumber'; Value = '3279526'; Query = @{} }
            @{ Case = 'an integer ticketNumber'; Key = 'ticketNumber'; Value = 3279526; Query = @{} }
            @{ Case = 'TicketNumber casing'; Key = 'TicketNumber'; Value = '3279526'; Query = @{} }
            @{ Case = 'a query string ticketNumber'; Key = $null; Value = $null; Query = @{ ticketNumber = '3279526' } }
            @{ Case = 'a query string TicketNumber when the body value is empty'; Key = 'ticketNumber'; Value = ''; Query = @{ TicketNumber = '3279526' } }
        ) {
            $Request = New-TicketTestRequest -Endpoint $Endpoint -TicketKey $Key -TicketValue $Value -Query $Query
            $Result = & "Invoke-$Endpoint" -Request $Request
            $script:TicketGateResult.Ok | Should -BeTrue
            $script:TicketGateResult.Ticket | Should -Be '3279526'
            $Result.StatusCode | Should -Be 200
        }

        It 'rejects <Case> with 400' -ForEach @(
            @{ Case = 'a missing ticket'; Key = $null; Value = $null }
            @{ Case = 'a short ticket'; Key = 'ticketNumber'; Value = '12345' }
            @{ Case = 'a long ticket'; Key = 'ticketNumber'; Value = 123456789 }
            @{ Case = 'a non-numeric ticket'; Key = 'ticketNumber'; Value = 'ABC1234' }
            @{ Case = 'several tickets'; Key = 'ticketNumber'; Value = @('3279526', '3279527') }
        ) {
            $Request = New-TicketTestRequest -Endpoint $Endpoint -TicketKey $Key -TicketValue $Value
            $Result = & "Invoke-$Endpoint" -Request $Request
            $Result.StatusCode | Should -Be 400
            ($Result.Body.Results -join ' ') | Should -Match 'ticketNumber must be 6 to 8 digits'
            Should -Invoke New-ExoRequest -Times 0
        }
    }

    It '<Endpoint> uses the body ticketNumber for the gate and the audit when the query string differs' -ForEach @(
        @{ Endpoint = 'AddOutboundSpamFilter' }
        @{ Endpoint = 'EditOutboundSpamFilter' }
        @{ Endpoint = 'RemoveOutboundSpamFilter' }
        @{ Endpoint = 'ToggleOutboundSpamFilterRule' }
    ) {
        $Request = New-TicketTestRequest -Endpoint $Endpoint -TicketKey 'ticketNumber' -TicketValue '3279526' -Query @{ ticketNumber = '1111111' }
        $Result = & "Invoke-$Endpoint" -Request $Request
        $Result.StatusCode | Should -Be 200
        $script:TicketGateResult.Ticket | Should -Be '3279526'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' -and $Request.ticketNumber -eq '3279526' }
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 0 -Exactly -ParameterFilter { $Ticket -eq '1111111' }
    }

    It '<Endpoint> returns 400 when tenantFilter is <Case>' -ForEach @(
        @{ Endpoint = 'EditOutboundSpamFilter'; Case = 'missing'; Tenant = $null }
        @{ Endpoint = 'RemoveOutboundSpamFilter'; Case = 'missing'; Tenant = $null }
        @{ Endpoint = 'ToggleOutboundSpamFilterRule'; Case = 'missing'; Tenant = $null }
        @{ Endpoint = 'EditOutboundSpamFilter'; Case = 'empty'; Tenant = '' }
        @{ Endpoint = 'RemoveOutboundSpamFilter'; Case = 'empty'; Tenant = '' }
        @{ Endpoint = 'ToggleOutboundSpamFilterRule'; Case = 'empty'; Tenant = '' }
    ) {
        $Body = @{ ticketNumber = '3279526'; policyIdentity = 'TestPolicy'; ruleIdentity = 'TestRule'; state = 'enable' }
        if ($null -ne $Tenant) { $Body.tenantFilter = $Tenant }
        $Result = & "Invoke-$Endpoint" -Request @{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'tenantFilter is required.'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'rejects a <Case> ticketNumber with 400' -ForEach @(
        @{ Case = 'empty'; Value = '' }
        @{ Case = 'whitespace'; Value = '   ' }
        @{ Case = 'null'; Value = $null }
        @{ Case = 'zero'; Value = 0 }
        @{ Case = 'false'; Value = $false }
        @{ Case = 'empty array'; Value = @() }
        @{ Case = 'single-element array'; Value = @('3279526') }
        @{ Case = 'non-ASCII digit'; Value = '٣٢٧٩٥٢٦' }
        @{ Case = 'trailing newline'; Value = "3279526`n" }
        @{ Case = 'empty object'; Value = @{} }
    ) {
        $Request = @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{ Name = 'TestPolicy'; From = 'user@domain.com'; selectedTenants = @(@{ value = 'tenant1.onmicrosoft.com' }); ticketNumber = $Value }
        }
        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        ($Result.Body.Results -join ' ') | Should -Match 'ticketNumber must be 6 to 8 digits'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'rejects <Case> dryRun with 400' -ForEach @(
        @{ Case = 'whitespace'; Value = '   ' }
        @{ Case = 'multi-element array'; Value = @($false, $true) }
    ) {
        $Request = @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ dryRun = 'false' }
            Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; policyIdentity = 'TestPolicy'; AutoForwardingMode = 'Off'; ticketNumber = '3279526'; dryRun = $Value }
        }
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'dryRun must be true or false.'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'keeps the resolved tenant and drops excluded keys for a <Case> body' -ForEach @(
        @{ Case = 'PSCustomObject'; Kind = 'object' }
        @{ Case = 'JObject'; Kind = 'jobject' }
        @{ Case = 'case-sensitive dictionary'; Kind = 'dictionary' }
    ) {
        $Json = '{"TenantFilter":"body.onmicrosoft.com","TicketNumber":3279526,"SelectedTenants":["x"],"From":["a@domain.com","b@domain.com"]}'
        $Body = switch ($Kind) {
            'object' { $Json | ConvertFrom-Json }
            'jobject' { , [Newtonsoft.Json.Linq.JObject]::Parse($Json) }
            'dictionary' {
                $Dictionary = [System.Collections.Generic.Dictionary[string, object]]::new()
                foreach ($Property in ($Json | ConvertFrom-Json).PSObject.Properties) { $Dictionary[$Property.Name] = $Property.Value }
                $Dictionary
            }
        }
        $ExpectedType = @{ object = 'PSCustomObject'; jobject = 'JObject'; dictionary = 'Dictionary`2' }
        $Body.GetType().Name | Should -Be $ExpectedType[$Kind]
        $Request = @{
            Headers = @{}
            Query   = @{ TENANTFILTER = 'query.onmicrosoft.com'; selectedTenants = 'y'; ticketNumber = '1111111' }
            Body    = $Body
        }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'gated.onmicrosoft.com' -ExcludeKeys 'selectedTenants'
        $Modified.Body.tenantFilter | Should -Be 'gated.onmicrosoft.com'
        $Modified.Body.ticketNumber | Should -Be '3279526'
        $Modified.Body.ContainsKey('selectedTenants') | Should -BeFalse
        @($Modified.Body.From) | Should -Be @('a@domain.com', 'b@domain.com')
    }

    It 'does not copy excluded keys that only appear in the query string' {
        $Request = @{ Headers = @{}; Query = @{ selectedTenants = 'y'; ticketNumber = '3279526' }; Body = @{ Name = 'TestPolicy' } }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'gated.onmicrosoft.com' -ExcludeKeys 'selectedTenants'
        $Modified.Body.ContainsKey('selectedTenants') | Should -BeFalse
        $Modified.Body.ticketNumber | Should -Be '3279526'
    }

    It 'keeps the resolved tenant when body and query name another tenant' {
        $Request = @{
            Headers = @{}
            Query   = @{ tenantFilter = 'query.onmicrosoft.com' }
            Body    = '{"TenantFilter":"body.onmicrosoft.com","ticketNumber":"3279526"}' | ConvertFrom-Json
        }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'gated.onmicrosoft.com'
        $Modified.Body.tenantFilter | Should -Be 'gated.onmicrosoft.com'
        $Modified.Body.ticketNumber | Should -Be '3279526'
    }

    It 'keeps body <BodyKey> when the query supplies a conflicting dryRun' -ForEach @(
        @{ BodyKey = 'WhatIf'; BodyValue = $true }
        @{ BodyKey = 'preview'; BodyValue = $true }
        @{ BodyKey = 'dryRun'; BodyValue = $true }
        @{ BodyKey = 'Preview'; BodyValue = $true }
    ) {
        $Body = @{ ticketNumber = '3279526' }
        $Body[$BodyKey] = $BodyValue
        $Request = @{ Headers = @{}; Query = @{ dryRun = 'false' }; Body = $Body }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'tenant1.onmicrosoft.com'
        $Modified.Body.ContainsKey('dryRun') | Should -Be ($BodyKey -eq 'dryRun')
        if ($BodyKey -ne 'dryRun') {
            $Modified.Body[$BodyKey] | Should -Be $true
        }
        $Gate = & $script:TicketGate -Request $Modified -IsWrite -DefaultDryRun
        $Gate.Ok | Should -BeTrue
        $Gate.DryRun | Should -BeTrue
    }

    It 'copies query dryRun when the body has no dryRun alias' {
        $Request = @{
            Headers = @{}
            Query   = @{ dryRun = 'false' }
            Body    = @{ ticketNumber = '3279526'; Name = 'TestPolicy' }
        }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'tenant1.onmicrosoft.com'
        $Modified.Body.dryRun | Should -Be 'false'
        $Gate = & $script:TicketGate -Request $Modified -IsWrite -DefaultDryRun
        $Gate.Ok | Should -BeTrue
        $Gate.DryRun | Should -BeFalse
    }

    It 'does not let query WhatIf replace a body dryRun' {
        $Request = @{
            Headers = @{}
            Query   = @{ WhatIf = 'false' }
            Body    = @{ ticketNumber = '3279526'; dryRun = $true }
        }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'tenant1.onmicrosoft.com'
        $Modified.Body.dryRun | Should -Be $true
        $Modified.Body.ContainsKey('WhatIf') | Should -BeFalse
        $Gate = & $script:TicketGate -Request $Modified -IsWrite -DefaultDryRun
        $Gate.DryRun | Should -BeTrue
    }
}

Describe 'OutboundSpamFilter Name and numeric input' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-CippException { param($Exception) @{ NormalizedError = $Exception.Message } }
        Mock Test-CippAccess { 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 500 } }
        Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
        Mock Test-CIPPOutboundSpamFilterInput { & $script:RealOutboundSpamFilterInput @PesterBoundParameters }
        $script:ExoCalls = @{}
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            $script:ExoCalls[$cmdlet] = $cmdParams
            [pscustomobject]@{ Identity = 'TestPolicy'; Guid = '12345'; Name = 'TestPolicy'; IsDefault = $false }
        }
    }

    It 'creates the policy when Name is <Case>' -ForEach @(
        @{ Case = 'a string'; NameJson = '"TestPolicy"' }
        @{ Case = 'a single-element array'; NameJson = '["TestPolicy"]' }
    ) {
        $Body = "{`"Name`":$NameJson,`"From`":`"user@domain.com`",`"selectedTenants`":[{`"value`":`"tenant1.onmicrosoft.com`"}],`"RecipientLimitExternalPerHour`":`"400`",`"dryRun`":false}" | ConvertFrom-Json
        $Result = Invoke-AddOutboundSpamFilter -Request @{ Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 200
        $script:ExoCalls['New-HostedOutboundSpamFilterPolicy'].Name | Should -BeOfType [string]
        $script:ExoCalls['New-HostedOutboundSpamFilterPolicy'].Name | Should -Be 'TestPolicy'
        $script:ExoCalls['New-HostedOutboundSpamFilterRule'].Name | Should -BeOfType [string]
        $script:ExoCalls['New-HostedOutboundSpamFilterPolicy'].RecipientLimitExternalPerHour | Should -BeOfType [int]
    }

    It 'rejects a Name array with several values' {
        $Body = '{"Name":["One","Two"],"From":"user@domain.com","selectedTenants":[{"value":"tenant1.onmicrosoft.com"}]}' | ConvertFrom-Json
        $Result = Invoke-AddOutboundSpamFilter -Request @{ Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'Name must be a single string'
    }

    It 'rejects a Name array holding <Case>' -ForEach @(
        @{ Case = 'an empty string'; NameJson = '[""]' }
        @{ Case = 'whitespace'; NameJson = '["   "]' }
        @{ Case = 'null'; NameJson = '[null]' }
        @{ Case = 'nothing'; NameJson = '[]' }
        @{ Case = 'an empty string and a name'; NameJson = '["","TestPolicy"]' }
    ) {
        $Body = "{`"Name`":$NameJson,`"From`":`"user@domain.com`",`"selectedTenants`":[{`"value`":`"tenant1.onmicrosoft.com`"}]}" | ConvertFrom-Json
        $Result = Invoke-AddOutboundSpamFilter -Request @{ Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'Name must be a single string.'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'edits a policy with a numeric string limit' {
        $Body = '{"tenantFilter":"tenant1.onmicrosoft.com","policyIdentity":"TestPolicy","RecipientLimitExternalPerHour":"400","dryRun":false}' | ConvertFrom-Json
        $Result = Invoke-EditOutboundSpamFilter -Request @{ Params = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 200
        $script:ExoCalls['Set-HostedOutboundSpamFilterPolicy'].RecipientLimitExternalPerHour | Should -BeOfType [int]
        $script:ExoCalls['Set-HostedOutboundSpamFilterPolicy'].RecipientLimitExternalPerHour | Should -Be 400
    }

    Context '<Field>' -ForEach @(
        @{ Field = 'RecipientLimitExternalPerHour' }
        @{ Field = 'RecipientLimitInternalPerHour' }
        @{ Field = 'RecipientLimitPerDay' }
        @{ Field = 'Priority' }
    ) {
        It 'accepts an integer, a JSON number, and a numeric string' {
            foreach ($Value in @(400, [long]400, '400')) {
                $Params = @{ $Field = $Value }
                (& $script:RealOutboundSpamFilterInput @Params).Ok | Should -BeTrue
            }
        }

        It 'rejects a single-element array' {
            $Params = @{ $Field = @(400) }
            $Result = & $script:RealOutboundSpamFilterInput @Params
            $Result.Ok | Should -BeFalse
            $Result.Message | Should -Be "$Field must be an integer."
        }

        It 'rejects non-integer values' {
            foreach ($Value in @('abc', '4.5', 4.5, '', $true)) {
                $Params = @{ $Field = $Value }
                $Result = & $script:RealOutboundSpamFilterInput @Params
                $Result.Ok | Should -BeFalse
                $Result.Message | Should -Be "$Field must be an integer."
            }
        }
    }

    It 'returns 400 when a limit overflows Int32' {
        $Body = '{"Name":"TestPolicy","From":"user@domain.com","selectedTenants":[{"value":"tenant1.onmicrosoft.com"}],"RecipientLimitExternalPerHour":99999999999}' | ConvertFrom-Json
        $Result = Invoke-AddOutboundSpamFilter -Request @{ Params = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }; Headers = @{}; Query = @{}; Body = $Body }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'RecipientLimitExternalPerHour must be an integer.'
    }

    It 'still enforces the limit range' {
        (& $script:RealOutboundSpamFilterInput -RecipientLimitExternalPerHour '10001').Message | Should -Match 'between 0 and 10000'
        (& $script:RealOutboundSpamFilterInput -Priority '-1').Message | Should -Match 'Priority must be 0 or greater'
    }
}

Describe 'OutboundSpamFilter confirmation flags' {
    BeforeEach {
        Mock Write-LogMessage { }
        Mock Get-CippException { param($Exception) @{ NormalizedError = $Exception.Message } }
        Mock Test-CippAccess { 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 500 } }
        Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
        $script:Policy = @{ Identity = 'Default'; IsDefault = $true; Name = 'Default'; AutoForwardingMode = 'Off' }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') { return $script:Policy }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') { return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = $script:Policy.Identity; From = @('user1@domain.com') } }
        }
    }

    Context 'query <QueryValue> and body <BodyValue>' -ForEach @(
        @{ QueryValue = 'false'; BodyValue = $true; Expected = 403 }
        @{ QueryValue = 'true'; BodyValue = $false; Expected = 403 }
        @{ QueryValue = ''; BodyValue = $true; Expected = 403 }
        @{ QueryValue = 'true'; BodyValue = $true; Expected = 200 }
    ) {
        It 'Edit on the Default policy returns <Expected>' {
            $Request = @{
                Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
                Headers = @{}
                Query   = @{ allowDefault = $QueryValue }
                Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; policyIdentity = 'Default'; AutoForwardingMode = 'Off'; allowDefault = $BodyValue; dryRun = $false }
            }
            $Result = Invoke-EditOutboundSpamFilter -Request $Request
            $Result.StatusCode | Should -Be $Expected
            if ($Expected -eq 403) {
                $Result.Body.Results | Should -Match 'allowDefault'
                Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'Set-*' }
            }
        }

        It 'Toggle disable on a Default rule returns <Expected>' {
            $Request = @{
                Params  = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
                Headers = @{}
                Query   = @{ allowDefault = $QueryValue }
                Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; ruleIdentity = 'TestRule'; state = 'disable'; allowDefault = $BodyValue; dryRun = $false }
            }
            $Result = Invoke-ToggleOutboundSpamFilterRule -Request $Request
            $Result.StatusCode | Should -Be $Expected
            if ($Expected -eq 403) {
                $Result.Body.Results | Should -Match 'allowDefault'
                Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'Disable-*' }
            }
        }

        It 'scope-widening Edit returns <Expected>' {
            $script:Policy = @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy'; AutoForwardingMode = 'On' }
            $Request = @{
                Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
                Headers = @{}
                Query   = @{ allowExternalForwarding = $QueryValue }
                Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; ruleIdentity = 'TestRule'; From = @('user1@domain.com', 'user2@domain.com'); allowExternalForwarding = $BodyValue; dryRun = $false }
            }
            $Result = Invoke-EditOutboundSpamFilter -Request $Request
            $Result.StatusCode | Should -Be $Expected
            if ($Expected -eq 403) {
                $Result.Body.Results | Should -Match 'Widening rule scope'
                Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'Set-*' }
            } else {
                Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterRule' }
            }
        }

        It 'Add with external forwarding follows the same rule' {
            $Request = @{
                Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
                Headers = @{}
                Query   = @{ allowExternalForwarding = $QueryValue }
                Body    = @{ Name = 'TestPolicy'; From = 'user@domain.com'; selectedTenants = @(@{ value = 'tenant1.onmicrosoft.com' }); AutoForwardingMode = 'On'; allowExternalForwarding = $BodyValue; dryRun = $false }
            }
            $Result = Invoke-AddOutboundSpamFilter -Request $Request
            if ($Expected -eq 403) {
                ($Result.Body.Results -join ' ') | Should -Match 'Explicit confirmation required via allowExternalForwarding'
                Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'New-*' }
            } else {
                Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'New-HostedOutboundSpamFilterPolicy' }
            }
        }
    }

    It 'rejects an invalid flag on the body even when the query value is valid' {
        $Request = @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ allowDefault = 'true' }
            Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; policyIdentity = 'Default'; AutoForwardingMode = 'Off'; allowDefault = 'maybe' }
        }
        $Result = Invoke-EditOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'allowDefault must be true or false.'
    }

    It 'accepts a JValue allowDefault on the body' {
        $Body = [pscustomobject]@{
            tenantFilter       = 'tenant1.onmicrosoft.com'
            policyIdentity     = 'Default'
            AutoForwardingMode = 'Off'
            dryRun             = $false
            ticketNumber       = '3279526'
            allowDefault       = [Newtonsoft.Json.Linq.JObject]::Parse('{"allowDefault":true}').allowDefault
        }
        $Body.allowDefault.GetType().Name | Should -Be 'JValue'
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterPolicy' }
    }

    It 'accepts a JValue allowExternalForwarding on the body' {
        $script:Policy = @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy'; AutoForwardingMode = 'On' }
        $Body = [pscustomobject]@{
            tenantFilter              = 'tenant1.onmicrosoft.com'
            ruleIdentity              = 'TestRule'
            From                      = @('user1@domain.com', 'user2@domain.com')
            dryRun                    = $false
            ticketNumber              = '3279526'
            allowExternalForwarding   = [Newtonsoft.Json.Linq.JObject]::Parse('{"allowExternalForwarding":true}').allowExternalForwarding
        }
        $Body.allowExternalForwarding.GetType().Name | Should -Be 'JValue'
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke New-ExoRequest -Times 1 -Exactly -ParameterFilter { $cmdlet -eq 'Set-HostedOutboundSpamFilterRule' }
    }

    It 'still fails closed when a JValue body flag conflicts with a false query flag' {
        $Body = [pscustomobject]@{
            tenantFilter       = 'tenant1.onmicrosoft.com'
            policyIdentity     = 'Default'
            AutoForwardingMode = 'Off'
            dryRun             = $false
            ticketNumber       = '3279526'
            allowDefault       = [Newtonsoft.Json.Linq.JObject]::Parse('{"allowDefault":true}').allowDefault
        }
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ allowDefault = 'false' }
            Body    = $Body
        }
        $Result.StatusCode | Should -Be 403
        $Result.Body.Results | Should -Match 'allowDefault'
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'Set-*' }
    }

    It 'unwraps a JValue confirmation flag to true and false' {
        $TrueFlag = [Newtonsoft.Json.Linq.JObject]::Parse('{"allowDefault":true}').allowDefault
        $FalseFlag = [Newtonsoft.Json.Linq.JObject]::Parse('{"allowDefault":false}').allowDefault
        $TrueFlag.GetType().Name | Should -Be 'JValue'
        $FalseFlag.GetType().Name | Should -Be 'JValue'
        Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue $null -BodyValue $TrueFlag | Should -BeTrue
        Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue $null -BodyValue $FalseFlag | Should -BeFalse
        Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue 'false' -BodyValue $TrueFlag | Should -BeFalse
    }

    It 'rejects a non-scalar JToken confirmation value' {
        $Resolved = Resolve-CIPPOutboundSpamFilterConfirmation -QueryValue $null -BodyValue ([Newtonsoft.Json.Linq.JArray]::Parse('[true]'))
        $Resolved | Should -Be 'invalid'
    }

    It 'rejects an array confirmation flag' {
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                tenantFilter       = 'tenant1.onmicrosoft.com'
                policyIdentity     = 'Default'
                AutoForwardingMode = 'Off'
                allowDefault       = @($true)
                dryRun             = $false
                ticketNumber       = '3279526'
            }
        }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'allowDefault must be true or false.'
        Should -Invoke New-ExoRequest -Times 0 -Exactly -ParameterFilter { $cmdlet -like 'Set-*' }
    }
}

Describe 'OutboundSpamFilter JObject endpoint bodies' {
    BeforeAll {
        . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')
        $script:JObjectTicketGate = ${function:Test-CIPPGuardedWriteRequest}
    }

    BeforeEach {
        $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new()
        Mock Write-LogMessage { }
        Mock Get-CippException { param($Exception) @{ NormalizedError = $Exception.Message } }
        Mock Test-CippAccess { 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 500 } }
        Mock Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result) 'audit-id-123' }
        Mock Test-CIPPGuardedWriteRequest {
            param($Request, [switch]$IsWrite, [switch]$DefaultDryRun)
            & $script:JObjectTicketGate -Request $Request -IsWrite:$IsWrite -DefaultDryRun:$DefaultDryRun
        }
        Mock Get-Tenants { @(@{ customerId = 'tenant1'; defaultDomainName = 'vistaholding365.onmicrosoft.com' }) }
        Mock Test-CIPPOutboundSpamFilterInput { & $script:RealOutboundSpamFilterInput @PesterBoundParameters }
        $script:Policy = @{ Identity = 'TestPolicy'; IsDefault = $false; Name = 'TestPolicy'; AutoForwardingMode = 'Off' }
        Mock New-ExoRequest {
            param($tenantid, $cmdlet, $cmdParams)
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterPolicy') { return $script:Policy }
            if ($cmdlet -eq 'Get-HostedOutboundSpamFilterRule') {
                return @{ Identity = 'TestRule'; HostedOutboundSpamFilterPolicy = $script:Policy.Identity; From = @('user1@domain.com') }
            }
            if ($cmdlet -like 'New-*' -or $cmdlet -like 'Set-*' -or $cmdlet -like 'Remove-*' -or $cmdlet -like 'Enable-*' -or $cmdlet -like 'Disable-*') {
                return [pscustomobject]@{ Identity = 'TestPolicy'; Guid = '12345'; Name = 'TestPolicy'; IsDefault = $false }
            }
            return @()
        }
    }

    It 'Add accepts the #3279526 payload as a JObject and audits the ticket' {
        $Json = @'
{
  "selectedTenants":[{"label":"Vista","value":"vistaholding365.onmicrosoft.com"}],
  "ticketNumber":"3279526",
  "reason":"Allow autoforward",
  "Name":"Allow AutoForward - SAlford (3279526)",
  "AutoForwardingMode":"On",
  "From":"SAlford@vistahold.com",
  "Priority":0,
  "Enabled":true,
  "ActionWhenThresholdReached":"BlockUserForToday",
  "NotifyOutboundSpam":true,
  "NotifyOutboundSpamRecipients":"Support@DFWMSP.com,CelerateccloudCIPP@dfwmsp.freshdesk.com",
  "BccSuspiciousOutboundMail":false,
  "allowExternalForwarding":true,
  "dryRun":true
}
'@
        $Result = Invoke-AddOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        }
        $Result.StatusCode | Should -Be 200
        ($Result.Body.Results -join ' ') | Should -Match 'Dry run completed'
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' }
    }

    It 'Edit accepts a JObject body with the tenant in the body' {
        $Json = '{"tenantFilter":"tenant1.onmicrosoft.com","policyIdentity":"TestPolicy","AutoForwardingMode":"Off","RecipientLimitExternalPerHour":400,"ticketNumber":"3279526","dryRun":true}'
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' }
    }

    It 'Edit accepts a JObject body with the tenant in the query string' {
        $Json = '{"policyIdentity":"TestPolicy","AutoForwardingMode":"Off","ticketNumber":"3279526","dryRun":true}'
        $Result = Invoke-EditOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'EditOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ tenantFilter = 'tenant1.onmicrosoft.com' }
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' }
    }

    It 'Remove accepts a JObject body' {
        $Json = '{"tenantFilter":"tenant1.onmicrosoft.com","policyIdentity":"TestPolicy","ticketNumber":"3279526","dryRun":true}'
        $Result = Invoke-RemoveOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' }
    }

    It 'Toggle accepts a JObject body' {
        $Json = '{"tenantFilter":"tenant1.onmicrosoft.com","ruleIdentity":"TestRule","state":"enable","ticketNumber":"3279526","dryRun":true}'
        $Result = Invoke-ToggleOutboundSpamFilterRule -Request @{
            Params  = @{ CIPPEndpoint = 'ToggleOutboundSpamFilterRule' }
            Headers = @{}
            Query   = @{}
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        }
        $Result.StatusCode | Should -Be 200
        Should -Invoke Add-CIPPGuardedWriteAudit -Times 1 -Exactly -ParameterFilter { $Ticket -eq '3279526' }
    }

    It '<Endpoint> rejects conflicting dryRun casings in a <Kind> body' -ForEach @(
        foreach ($Name in 'AddOutboundSpamFilter', 'EditOutboundSpamFilter', 'RemoveOutboundSpamFilter', 'ToggleOutboundSpamFilterRule') {
            foreach ($BodyKind in 'JObject', 'Dictionary') { @{ Endpoint = $Name; Kind = $BodyKind } }
        }
    ) {
        $Json = '{"selectedTenants":[{"label":"Vista","value":"vistaholding365.onmicrosoft.com"}],"tenantFilter":"tenant1.onmicrosoft.com","Name":"TestPolicy","From":"user1@domain.com","policyIdentity":"TestPolicy","ruleIdentity":"TestRule","state":"enable","ticketNumber":"3279526","dryRun":true,"DryRun":false}'
        $Request = @{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = @{}; Query = @{} }
        if ($Kind -eq 'JObject') {
            $Request.Body = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        } else {
            $Request.Body = $Json | ConvertFrom-Json -AsHashtable
        }
        $Result = & "Invoke-$Endpoint" -Request $Request
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'Request body is invalid.'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'rejects conflicting query casings' {
        $Result = Invoke-RemoveOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query   = '{"dryRun":"true","DryRun":"false"}' | ConvertFrom-Json -AsHashtable
            Body    = @{ tenantFilter = 'tenant1.onmicrosoft.com'; policyIdentity = 'TestPolicy'; ticketNumber = '3279526' }
        }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Be 'Request body is invalid.'
        Should -Invoke New-ExoRequest -Times 0
    }

    It 'accepts repeated casings that hold the same value' {
        $Result = Invoke-RemoveOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'RemoveOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = [Newtonsoft.Json.Linq.JObject]::Parse('{"tenantFilter":"tenant1.onmicrosoft.com","policyIdentity":"TestPolicy","ticketNumber":"3279526","dryRun":true,"DryRun":true}')
        }
        $Result.StatusCode | Should -Be 200
    }

    It 'makes the gate reject a conflicting body passed straight to the helper' {
        $Request = @{ Headers = @{}; Query = @{}; Body = [Newtonsoft.Json.Linq.JObject]::Parse('{"ticketNumber":"3279526","dryRun":true,"DryRun":false}') }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'tenant1.onmicrosoft.com'
        $Gate = & $script:JObjectTicketGate -Request $Modified -IsWrite -DefaultDryRun
        $Gate.StatusCode | Should -Be 400
        $Gate.Message | Should -Be 'Request body is invalid.'
    }
}
