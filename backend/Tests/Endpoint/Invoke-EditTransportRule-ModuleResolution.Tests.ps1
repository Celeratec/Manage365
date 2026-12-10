BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    
    # Import the real CIPPCore module to verify all functions are exported
    Import-Module (Join-Path $RepoRoot 'Modules/CIPPCore/CIPPCore.psd1') -Force -ErrorAction Stop
}

Describe 'Invoke-EditTransportRule function resolution' {
    It 'can resolve all guarded write helper functions' {
        $RequiredFunctions = @(
            'Test-CIPPTransportRuleGuardedMode'
            'Test-CIPPGuardedTenantWritesEnabled'
            'Merge-CIPPTransportRuleGuardedRequestBody'
            'Test-CIPPGuardedWriteRequest'
            'ConvertTo-CIPPTransportRuleGuardedFields'
            'Get-CIPPTransportRuleProjection'
            'Add-CIPPGuardedWriteAudit'
        )
        
        foreach ($FunctionName in $RequiredFunctions) {
            $Command = Get-Command -Name $FunctionName -ErrorAction SilentlyContinue
            $Command | Should -Not -BeNullOrEmpty -Because "Function '$FunctionName' should be exported by CIPPCore module"
            $Command.CommandType | Should -Be 'Function'
        }
    }

    It 'Merge-CIPPTransportRuleGuardedRequestBody actually merges query to body' {
        $TestRequest = [pscustomobject]@{
            Query = @{
                ticketNumber = '1234567'
                dryRun = 'true'
                tenantFilter = 'test.onmicrosoft.com'
            }
            Body = [pscustomobject]@{
                guid = '11111111-1111-1111-1111-111111111111'
                state = 'Enable'
            }
        }
        
        $Result = Merge-CIPPTransportRuleGuardedRequestBody -Request $TestRequest
        $Result | Should -Not -BeNullOrEmpty
        $Result.Body | Should -Not -BeNullOrEmpty
        $Result.Body.ticketNumber | Should -Be '1234567'
        $Result.Body.dryRun | Should -Be 'true'
        $Result.Body.tenantFilter | Should -Be 'test.onmicrosoft.com'
        $Result.Body.guid | Should -Be '11111111-1111-1111-1111-111111111111'
        $Result.Body.state | Should -Be 'Enable'
    }
}
