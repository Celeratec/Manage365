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
    function Get-Tenants { param($IncludeErrors) }
    function Test-CippAccess { param($Request, [switch]$TenantList) }
    function Get-CippBulkStatusCode { param($Total, $Failed) }
    function Get-CIPPFeatureFlag { param($Id) }
    function Test-CIPPGuardedTenantWritesEnabled { }
    function Test-CIPPGuardedWriteRequest { param($Request, [switch]$IsWrite, [switch]$DefaultDryRun) }
    function Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, $DryRun, $Result) }
    function Test-CIPPOutboundSpamFilterInput { param($Identity, $RecipientLimitExternalPerHour, $RecipientLimitInternalPerHour, $RecipientLimitPerDay, $Priority, $From, $SenderDomainIs, $FromMemberOf) }
    
    . (Join-Path $ValidatorPath 'Test-CIPPOutboundSpamFilterInput.ps1')
    . (Join-Path $ModulePath 'Invoke-ListOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-AddOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-EditOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-RemoveOutboundSpamFilter.ps1')
    . (Join-Path $ModulePath 'Invoke-ToggleOutboundSpamFilterRule.ps1')
    
    Mock Get-CIPPFeatureFlag { [PSCustomObject]@{ Enabled = $true } }
    Mock Test-CIPPGuardedTenantWritesEnabled { $true }
    Mock Test-CIPPGuardedWriteRequest {
        [PSCustomObject]@{
            Ok = $true
            Tenant = 'tenant.onmicrosoft.com'
            Ticket = '123456'
            Caller = 'test@example.com'
            WhatIf = $false
            StatusCode = 200
        }
    }
    Mock Add-CIPPGuardedWriteAudit { 'audit-id-123' }
    Mock Test-CIPPOutboundSpamFilterInput { [PSCustomObject]@{ Ok = $true } }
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
