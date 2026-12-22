BeforeAll {
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CIPPTable { param($TableName) @{} }
    function Add-CIPPAzDataTableEntity { param($Entity, [switch]$Force) $script:SavedConfig = $Entity.config | ConvertFrom-Json }
    function Add-AzDataTableEntity { param($Entity, [switch]$Force) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
    function Set-ExtensionAPIKey { param($Extension, $APIKey) $script:SecretWrites += $Extension }
    function Register-CIPPExtensionScheduledTasks {
        param([switch]$Reschedule, $NextSync, $Extensions)
        if ($null -eq $script:SavedConfig) { throw 'Configuration must be saved before scheduling.' }
        $script:ScheduleCalls += @{ Reschedule = $Reschedule.IsPresent; NextSync = $NextSync; Extensions = $Extensions }
    }
    . "$PSScriptRoot/../../Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ExecExtensionsConfig.ps1"
}

Describe 'Extension configuration save ordering' {
    BeforeEach {
        $script:SavedConfig = $null
        $script:ScheduleCalls = @()
        $request = @{
            Params  = @{ CIPPEndpoint = 'ExecExtensionsConfig' }
            Headers = @{ 'x-ms-original-url' = 'http://localhost:4280/api/ExecExtensionsConfig' }
            Body    = [PSCustomObject]@{ Sherweb = [PSCustomObject]@{ Enabled = $true; APIKey = 'SentToKeyVault' } }
        }
    }
    It 'persists extension settings before registering schedules' {
        $response = Invoke-ExecExtensionsConfig -Request $request
        $response.Body.Results | Should -BeLike 'Successfully saved*'
        $script:SavedConfig.Sherweb.Enabled | Should -BeTrue
        $script:ScheduleCalls.Count | Should -Be 1
        $script:ScheduleCalls[0].Reschedule | Should -BeFalse
    }
}

Describe 'Extension API key secret names' {
    BeforeEach {
        $script:SavedConfig = $null
        $script:ScheduleCalls = @()
        $script:SecretWrites = @()
    }

    It 'refuses to write API key secret <SecretName> and saves nothing' -ForEach @(
        @{ SecretName = 'RefreshToken' }
        @{ SecretName = 'ApplicationSecret' }
        @{ SecretName = 'refreshtoken' }
        @{ SecretName = '11111111-2222-3333-4444-555555555555' }
        @{ SecretName = 'HaloPSA' }
        @{ SecretName = 'Hudu' }
    ) {
        $Body = [PSCustomObject]@{}
        $Body | Add-Member -NotePropertyName $SecretName -NotePropertyValue ([PSCustomObject]@{ APIKey = 'attacker-value' })
        $request = @{
            Params  = @{ CIPPEndpoint = 'ExecExtensionsConfig' }
            Headers = @{ 'x-ms-original-url' = 'http://localhost:4280/api/ExecExtensionsConfig' }
            Body    = $Body
        }
        $response = Invoke-ExecExtensionsConfig -Request $request
        $response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $response.Body.Results | Should -BeLike '*only be stored for known extensions*'
        $script:SecretWrites | Should -BeNullOrEmpty
        $script:SavedConfig | Should -BeNullOrEmpty
    }

    It 'writes a new API key for a known extension' {
        $request = @{
            Params  = @{ CIPPEndpoint = 'ExecExtensionsConfig' }
            Headers = @{ 'x-ms-original-url' = 'http://localhost:4280/api/ExecExtensionsConfig' }
            Body    = [PSCustomObject]@{ Sherweb = [PSCustomObject]@{ Enabled = $true; APIKey = 'new-key' } }
        }
        $response = Invoke-ExecExtensionsConfig -Request $request
        $response.Body.Results | Should -BeLike 'Successfully saved*'
        $script:SecretWrites | Should -Be @('Sherweb')
        $script:SavedConfig.Sherweb.APIKey | Should -Be 'SentToKeyVault'
    }
}
