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
    function Test-CIPPOutboundSpamFilterInput { param($Identity, $Name, $RecipientLimitExternalPerHour, $RecipientLimitInternalPerHour, $RecipientLimitPerDay, $Priority, $From, $SenderDomainIs, $FromMemberOf) }
    function Get-CIPPRequestBag { param($Request, [string]$Name) }
    function ConvertTo-CIPPGuardedWriteHashtable { param($InputObject) }
    function ConvertTo-CIPPGuardedWritePlainValue { param($Value) }
    function Get-CIPPGuardedWriteRequestValue { param($Request, [string[]]$Name, [switch]$BodyOnly, [switch]$QueryOnly) }
    function New-CIPPGuardedWriteModifiedRequest { param($Request, [string]$TenantFilter, [string[]]$ExcludeBodyKeys) }
    function ConvertTo-CIPPOutboundSpamFilterName { param($Name) }
    function ConvertTo-CIPPOutboundSpamFilterInt { param($Value) }
    
    $GuardedPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite'
    . (Join-Path $GuardedPath 'Get-CIPPGuardedWriteRequestValue.ps1')
    . (Join-Path $GuardedPath 'New-CIPPGuardedWriteModifiedRequest.ps1')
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
                ticketNumber = '3279526'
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
                ticketNumber = '3279526'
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
                ticketNumber = '3279526'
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
                ticketNumber = '3279526'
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
                ticketNumber = '3279526'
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
                ticketNumber = '3279526'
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

Describe 'Test-CIPPOutboundSpamFilterInput - Name and RecipientLimit coercion' {
    It 'accepts Name as a string and as a single-element array' {
        (& $script:RealOutboundSpamFilterInput -Name 'Policy One').Ok | Should -BeTrue
        $Array = & $script:RealOutboundSpamFilterInput -Name @('Policy One')
        $Array.Ok | Should -BeTrue
        $Array.Name | Should -Be 'Policy One'
    }

    It 'accepts RecipientLimitExternalPerHour as int and numeric string; rejects non-numeric' {
        (& $script:RealOutboundSpamFilterInput -Name 'P' -RecipientLimitExternalPerHour 400).Ok | Should -BeTrue
        (& $script:RealOutboundSpamFilterInput -Name 'P' -RecipientLimitExternalPerHour '400').Ok | Should -BeTrue
        $Bad = & $script:RealOutboundSpamFilterInput -Name 'P' -RecipientLimitExternalPerHour 'nope'
        $Bad.Ok | Should -BeFalse
        $Bad.Message | Should -Match 'RecipientLimitExternalPerHour must be an integer'
    }

    It 'accepts sibling RecipientLimit* fields as numeric strings' {
        $Result = & $script:RealOutboundSpamFilterInput -Name 'P' `
            -RecipientLimitInternalPerHour '100' `
            -RecipientLimitPerDay '1000' `
            -Priority '2'
        $Result.Ok | Should -BeTrue
    }
}

Describe 'OutboundSpamFilter request body parsing (Hashtable and PSCustomObject)' {
    BeforeAll {
        $GuardedRoot = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))) 'Modules/CIPPCore/Public/GuardedWrite'
        . (Join-Path $GuardedRoot 'Get-CIPPGuardedWriteRequestValue.ps1')
        . (Join-Path $GuardedRoot 'New-CIPPGuardedWriteModifiedRequest.ps1')
        . (Join-Path $GuardedRoot 'Test-CIPPGuardedWriteRequest.ps1')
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
        $script:LastGateBody.Keys | Should -Not -Contain 'selectedTenants'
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
        $script:LastGateBody.Keys | Should -Not -Contain 'selectedTenants'
    }

    It 'AddOutboundSpamFilter accepts production selectedTenants array shape with integer ticketNumber (Freshdesk 3279526)' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'vistaholding365.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock New-ExoRequest { return @() }

        $Json = '{"selectedTenants":[{"label":"Vista","value":"vistaholding365.onmicrosoft.com"}],"tenantFilter":"vistaholding365.onmicrosoft.com","ticketNumber":3279526,"reason":"Allow autoforward","Name":"Allow AutoForward - SAlford (3279526)","AutoForwardingMode":"Off","From":"SAlford@vistahold.com","Priority":0,"Enabled":true,"dryRun":true}'
        $Body = $Json | ConvertFrom-Json
        $Request = @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }

        $Result = Invoke-AddOutboundSpamFilter -Request $Request
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Dry run completed'
        $script:LastGateBody.ticketNumber | Should -Be '3279526'
        $script:LastGateBody.tenantFilter | Should -Be 'vistaholding365.onmicrosoft.com'
    }

    It 'AddOutboundSpamFilter accepts TicketNumber casing and query-string ticketNumber' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock New-ExoRequest { return @() }

        $Cased = Invoke-AddOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                Name            = 'TestPolicy'
                From            = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
                TicketNumber    = '3279526'
                dryRun          = $true
            }
        }
        $Cased.StatusCode | Should -Be 200
        $script:LastGateBody.TicketNumber | Should -Be '3279526'

        $FromQuery = Invoke-AddOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{ ticketNumber = '3279526' }
            Body    = @{
                Name            = 'TestPolicy'
                From            = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
                dryRun          = $true
            }
        }
        $FromQuery.StatusCode | Should -Be 200
        $script:LastGateBody.ticketNumber | Should -Be '3279526'
    }

    It 'AddOutboundSpamFilter rejects an invalid ticket with HTTP 400 (not 500)' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }

        $Result = Invoke-AddOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = @{
                Name            = 'TestPolicy'
                From            = @('user@domain.com')
                selectedTenants = @{ value = @('tenant1.onmicrosoft.com') }
                ticketNumber    = '12'
            }
        }
        $Result.StatusCode | Should -Be 400
        $Result.Body.Results | Should -Match 'ticketNumber must be 6 to 8 digits'
    }

    It 'AddOutboundSpamFilter normalizes Newtonsoft JObject bodies so ticketNumber reaches the gate' {
        Mock Get-Tenants { return @(@{ customerId = 'tenant1'; defaultDomainName = 'tenant1.onmicrosoft.com' }) }
        Mock Test-CippAccess { param($Request, [switch]$TenantList) return 'AllTenants' }
        Mock Get-CippBulkStatusCode { param($Total, $Failed) if ($Failed -eq 0) { 200 } else { 207 } }
        Mock New-ExoRequest { return @() }

        $Json = '{"Name":"TestPolicy","From":["user@domain.com"],"selectedTenants":[{"label":"t","value":"tenant1.onmicrosoft.com"}],"ticketNumber":"3279526","dryRun":true}'
        $Body = [Newtonsoft.Json.Linq.JObject]::Parse($Json)
        ($Body.PSObject.Properties | Measure-Object).Count | Should -Be 0

        $Result = Invoke-AddOutboundSpamFilter -Request @{
            Params  = @{ CIPPEndpoint = 'AddOutboundSpamFilter' }
            Headers = @{}
            Query   = @{}
            Body    = $Body
        }
        $Result.StatusCode | Should -Be 200
        $Result.Body.Results[0] | Should -Match 'Dry run completed'
        $script:LastGateBody.ticketNumber | Should -Be '3279526'
    }
}

Describe 'New-CIPPGuardedWriteModifiedRequest tenantFilter lock' {
    It 'does not let a body tenantFilter replace the gated tenant' {
        $Request = @{
            Body    = @{ tenantFilter = 'body-tenant.onmicrosoft.com'; ticketNumber = '3279526'; dryRun = $true }
            Query   = @{ tenantFilter = 'query-tenant.onmicrosoft.com' }
            Headers = @{}
        }
        $Modified = New-CIPPGuardedWriteModifiedRequest -Request $Request -TenantFilter 'query-tenant.onmicrosoft.com' -ExcludeBodyKeys @('tenantFilter')
        $Modified.Body.tenantFilter | Should -Be 'query-tenant.onmicrosoft.com'
        $Modified.Body.ticketNumber | Should -Be '3279526'
    }
}
