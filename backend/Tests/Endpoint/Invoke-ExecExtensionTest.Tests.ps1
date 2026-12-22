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
    function Get-CIPPAzDataTableEntity { @{} }
    . "$PSScriptRoot/../../Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Extensions/Invoke-ExecExtensionTest.ps1"
}

Describe 'Invoke-ExecExtensionTest extensionName validation' {
    It 'returns HTTP 400 for unsupported extensionName <Name>' -ForEach @(
        @{ Name = 'HaloPSA' }
        @{ Name = 'Hudu' }
        @{ Name = 'UnknownExt' }
        @{ Name = '' }
    ) {
        $Request = [pscustomobject]@{
            Query = [pscustomobject]@{ extensionName = $Name }
        }
        $Response = Invoke-ExecExtensionTest -Request $Request -TriggerMetadata $null
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        $Response.Body.Results | Should -Match 'Unsupported extensionName'
    }
}
