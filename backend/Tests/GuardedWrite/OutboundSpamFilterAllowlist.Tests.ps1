BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $AllowlistPath = Join-Path $RepoRoot 'Config/GuardedWrites/ExoCmdletAllowlist.json'
    $script:Allowlist = Get-Content -LiteralPath $AllowlistPath -Raw | ConvertFrom-Json
}

Describe 'Outbound spam filter cmdlets are excluded from generic allowlist' {
    It 'Get-HostedOutboundSpamFilterPolicy is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Get-HostedOutboundSpamFilterPolicy'
    }
    
    It 'New-HostedOutboundSpamFilterPolicy is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'New-HostedOutboundSpamFilterPolicy'
    }
    
    It 'Set-HostedOutboundSpamFilterPolicy is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Set-HostedOutboundSpamFilterPolicy'
    }
    
    It 'Remove-HostedOutboundSpamFilterPolicy is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Remove-HostedOutboundSpamFilterPolicy'
    }
    
    It 'Get-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Get-HostedOutboundSpamFilterRule'
    }
    
    It 'New-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'New-HostedOutboundSpamFilterRule'
    }
    
    It 'Set-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Set-HostedOutboundSpamFilterRule'
    }
    
    It 'Remove-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Remove-HostedOutboundSpamFilterRule'
    }
    
    It 'Enable-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Enable-HostedOutboundSpamFilterRule'
    }
    
    It 'Disable-HostedOutboundSpamFilterRule is not in the allowlist' {
        $script:Allowlist.PSObject.Properties.Name | Should -Not -Contain 'Disable-HostedOutboundSpamFilterRule'
    }
}
