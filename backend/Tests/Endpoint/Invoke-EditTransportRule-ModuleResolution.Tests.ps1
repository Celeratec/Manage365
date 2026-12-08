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
}
