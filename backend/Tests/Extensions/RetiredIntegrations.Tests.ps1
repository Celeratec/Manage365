# HaloPSA and Hudu were removed. Stored configuration, queued work and PSA requests that still
# name them must fail visibly instead of being reported as delivered or synced.

BeforeAll {
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    $Root = Join-Path $PSScriptRoot '../../Modules'
    function Get-CIPPTable { param($TableName) @{} }
    function Get-CIPPAzDataTableEntity { param($Filter) [pscustomobject]@{ config = $script:StoredConfig } }
    function New-GradientAlert { param($Title, $Description, $Client) $script:GradientCalls++ }
    function Invoke-CustomDataSync { param($TenantFilter) }
    function Get-CippException { param($Exception) @{} }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
    . (Join-Path $Root 'CippExtensions/Public/New-CippExtAlert.ps1')
    . (Join-Path $Root 'CippExtensions/Public/Extension Functions/Push-CippExtensionData.ps1')
    . (Join-Path $Root 'CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ListExtensionsConfig.ps1')
    . (Join-Path $Root 'CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ExecExtensionSync.ps1')
    . (Join-Path $Root 'CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ExecExtensionMapping.ps1')
    . (Join-Path $Root 'CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ExecExtensionsConfig.ps1')
}

Describe 'Retired HaloPSA and Hudu integrations' {
    BeforeEach { $script:GradientCalls = 0 }

    It 'reports a failure when only a legacy HaloPSA row is enabled' {
        $script:StoredConfig = '{"HaloPSA":{"Enabled":true}}'
        $Out = @(New-CippExtAlert -Alert ([pscustomobject]@{ AlertTitle = 't'; AlertText = 'x'; TenantId = 'c' }))
        @($Out | Where-Object { $_ -match '^Failed' }).Count | Should -BeGreaterThan 0
    }

    It 'reports a failure for a ticket-note request even when Gradient is enabled' {
        $script:StoredConfig = '{"Gradient":{"enabled":true}}'
        $Out = @(New-CippExtAlert -Alert ([pscustomobject]@{ AlertTitle = 't'; AlertText = 'x'; TenantId = 'c'; PsaTicketId = 42 }))
        $script:GradientCalls | Should -Be 1
        @($Out | Where-Object { $_ -match '^Failed' }).Count | Should -Be 1
    }

    It 'reports no failure when Gradient handles a plain alert' {
        $script:StoredConfig = '{"Gradient":{"enabled":true}}'
        $Out = @(New-CippExtAlert -Alert ([pscustomobject]@{ AlertTitle = 't'; AlertText = 'x'; TenantId = 'c' }))
        @($Out | Where-Object { $_ -match '^Failed' }).Count | Should -Be 0
    }

    It 'fails queued Hudu push work instead of completing it' {
        $script:StoredConfig = '{"Hudu":{"Enabled":true}}'
        { Push-CippExtensionData -TenantFilter 'contoso.com' -Extension 'Hudu' } | Should -Throw '*not supported*'
    }

    It 'hides stored HaloPSA and Hudu settings from the config list' {
        $script:StoredConfig = '{"HaloPSA":{"Enabled":true},"Hudu":{"Enabled":true},"NinjaOne":{"Enabled":true}}'
        $Response = Invoke-ListExtensionsConfig -Request @{} -TriggerMetadata $null
        $Response.Body.PSObject.Properties.Name | Should -Not -Contain 'HaloPSA'
        $Response.Body.PSObject.Properties.Name | Should -Not -Contain 'Hudu'
        $Response.Body.NinjaOne.Enabled | Should -BeTrue
    }

    It 'reports a failure for an alert whose reference names a ticket' {
        $script:StoredConfig = '{"Gradient":{"enabled":true}}'
        $Out = @(New-CippExtAlert -Alert ([pscustomobject]@{ AlertTitle = 't'; AlertText = 'x'; TenantId = 'c'; Reference = 'Task [ID:1528]' }))
        @($Out | Where-Object { $_ -match '^Failed' }).Count | Should -Be 1
    }

    It 'returns 400 for retired mapping operations' -ForEach @(
        @{ Query = @{ List = 'Hudu' } }
        @{ Query = @{ AddMapping = 'HaloPSAFields' } }
        @{ Query = @{ AutoMapping = 'HaloPSA' } }
    ) {
        $Response = Invoke-ExecExtensionMapping -Request ([pscustomobject]@{ Query = [pscustomobject]$Query; Params = @{}; Headers = @{} }) -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
    }

    It 'returns 400 when a save includes a retired integration' {
        $Request = [pscustomobject]@{ Body = [pscustomobject]@{ Hudu = [pscustomobject]@{ Enabled = $true } }; Params = @{}; Headers = @{} }
        $Response = Invoke-ExecExtensionsConfig -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
    }

    It 'returns 400 for a Hudu sync request' {
        $Response = Invoke-ExecExtensionSync -Request ([pscustomobject]@{ Query = [pscustomobject]@{ Extension = 'Hudu' } }) -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
    }
}
