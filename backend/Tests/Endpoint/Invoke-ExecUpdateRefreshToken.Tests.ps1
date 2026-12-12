BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Get-CippKeyVaultName { 'kv-test' }
    function Get-CIPPAuthentication { }
    function Get-CIPPTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) [pscustomobject]@{} }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Set-CippKeyVaultSecret { param($VaultName, $Name, $SecretValue) }
    function Clear-CippTokenCache { param($TenantFilter) }
    function Set-CIPPCredentialVersion { }
    function New-CippQueueEntry { param($Name, $TotalTasks) [pscustomobject]@{ RowKey = 'q1' } }
    function Start-CIPPOrchestrator { param($InputObject) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { param($Exception) [pscustomobject]@{ NormalizedError = $Exception.Exception.Message } }

    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ExecUpdateRefreshToken.ps1' | Select-Object -First 1).FullName

    function New-Request {
        param([string]$TenantId)
        [pscustomobject]@{
            Params  = [pscustomobject]@{ CIPPEndpoint = 'ExecUpdateRefreshToken' }
            Headers = @{}
            Body    = [pscustomobject]@{
                tenantId     = $TenantId
                refreshtoken = 'token-value'
            }
        }
    }
}

Describe 'Invoke-ExecUpdateRefreshToken secret name guard' {
    BeforeEach {
        $env:TenantID = '11111111-1111-1111-1111-111111111111'
        $env:AzureWebJobsStorage = 'DefaultEndpointsProtocol=https'
        Mock Set-CippKeyVaultSecret { }
        Mock Clear-CippTokenCache { }
        Mock Set-CIPPCredentialVersion { }
        Mock Write-LogMessage { }
        Mock Start-CIPPOrchestrator { }
        Mock New-CippQueueEntry { [pscustomobject]@{ RowKey = 'q1' } }
    }

    It 'rejects a non-GUID tenantId used as a Key Vault secret name' {
        $Response = Invoke-ExecUpdateRefreshToken -Request (New-Request -TenantId 'ApplicationSecret') -TriggerMetadata $null
        $Response.StatusCode | Should -Be 500
        "$($Response.Body.Results.resultText)" | Should -Match 'tenant GUID'
        Should -Invoke Set-CippKeyVaultSecret -Times 0
    }

    It 'writes a per-tenant secret when tenantId is a GUID' {
        $TenantGuid = '22222222-2222-2222-2222-222222222222'
        $Response = Invoke-ExecUpdateRefreshToken -Request (New-Request -TenantId $TenantGuid) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke Set-CippKeyVaultSecret -Times 1 -ParameterFilter { $Name -eq $TenantGuid }
    }

    It 'writes the fixed RefreshToken secret for the partner tenant GUID' {
        $Response = Invoke-ExecUpdateRefreshToken -Request (New-Request -TenantId $env:TenantID) -TriggerMetadata $null
        $Response.StatusCode | Should -Be 200
        Should -Invoke Set-CippKeyVaultSecret -Times 1 -ParameterFilter { $Name -eq 'RefreshToken' }
    }
}
