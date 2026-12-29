# Loads CIPPCore as a module, the way Craft runs it, so a helper that CIPPCore does not export fails here.
BeforeAll {
    $ModulesRoot = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))) 'Modules'
    $script:CoreRoot = Join-Path $ModulesRoot 'CIPPCore'
    $script:EndpointRoot = Join-Path $ModulesRoot 'CIPPHTTP/Public/Entrypoints/HTTP Functions/Email-Exchange/OutboundSpamFilter'
    Import-Module (Join-Path $script:CoreRoot 'CIPPCore.psd1') -Force -ErrorAction Stop 3>$null
}

AfterAll {
    Remove-Module CIPPCore -Force -ErrorAction SilentlyContinue
}

Describe 'OutboundSpamFilter helpers across the CIPPCore module boundary' {
    It 'exports every CIPPCore function the endpoints call' {
        $CoreFunctions = @{}
        Get-ChildItem -Path (Join-Path $script:CoreRoot 'Public'), (Join-Path $script:CoreRoot 'Private') -Recurse -Filter '*.ps1' | ForEach-Object {
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$null)
            $Ast.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false) | ForEach-Object { $CoreFunctions[$_.Name] = $true }
        }

        $Called = Get-ChildItem -Path $script:EndpointRoot -Filter '*.ps1' | ForEach-Object {
            $Ast = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$null)
            $Ast.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() }
        } | Where-Object { $_ -and $CoreFunctions.ContainsKey($_) } | Sort-Object -Unique

        $Called | Should -Contain 'ConvertTo-CIPPOutboundSpamFilterHashtable'
        $Called | Should -Contain 'New-CIPPOutboundSpamFilterGuardedRequest'
        $Called | Should -Contain 'Test-CIPPOutboundSpamFilterInput'
        $Called | Should -Contain 'Resolve-CIPPOutboundSpamFilterConfirmation'
        $Exported = (Get-Module CIPPCore).ExportedFunctions
        foreach ($Name in $Called) {
            $Exported.ContainsKey($Name) | Should -BeTrue -Because "$Name is called from CIPPHTTP"
        }
    }

    It 'runs the exported helpers from outside the module' {
        $Request = [pscustomobject]@{ Headers = @{}; Query = @{}; Body = ('{"ticketNumber":3279526}' | ConvertFrom-Json) }
        $Modified = New-CIPPOutboundSpamFilterGuardedRequest -Request $Request -TenantFilter 'tenant1.onmicrosoft.com'
        $Modified.Body.ticketNumber | Should -Be '3279526'
        (Test-CIPPGuardedWriteRequest -Request $Modified -IsWrite -DefaultDryRun).Ticket | Should -Be '3279526'
        (Test-CIPPOutboundSpamFilterInput -Name @('TestPolicy') -RecipientLimitExternalPerHour ([long]400)).Ok | Should -BeTrue
    }
}
