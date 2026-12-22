# Manual credential writes are split out from ExecCombinedSetup into ExecCombinedSetupManual
# so that replacing CIPP-SAM Key Vault secrets requires CIPP.SuperAdmin.ReadWrite.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $SetupPath = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Setup/Invoke-ExecCombinedSetup.ps1'
    $ManualPath = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/CIPP/Setup/Invoke-ExecCombinedSetupManual.ps1'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CippKeyVaultName { 'test-kv' }
    function Set-CippKeyVaultSecret { param($VaultName, $Name, $SecretValue) }
    function Get-CIPPTable { param($tablename) @{ Context = 'stub' } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Set-CIPPCredentialVersion { }
    function Get-CIPPAuthentication { }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }

    . $SetupPath
    . $ManualPath
}

Describe 'ExecCombinedSetup manual credential split' {
    BeforeEach {
        $script:KvWrites = [System.Collections.Generic.List[string]]::new()
        Mock -CommandName Get-CippKeyVaultName -MockWith { 'test-kv' }
        Mock -CommandName Set-CippKeyVaultSecret -MockWith { $script:KvWrites.Add($Name) }
        Mock -CommandName Get-CIPPTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { }
        Mock -CommandName Set-CIPPCredentialVersion -MockWith { }
        Mock -CommandName Get-CIPPAuthentication -MockWith { }
        Mock -CommandName Write-LogMessage -MockWith { }
    }

    It 'refuses selectedOption=Manual on ExecCombinedSetup with 403 and writes nothing to Key Vault' {
        $Request = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecCombinedSetup' }
            Headers = @{}
            Body    = [pscustomobject]@{
                selectedOption    = 'Manual'
                tenantId          = '11111111-1111-1111-1111-111111111111'
                applicationSecret = 'new-secret'
            }
        }

        $Response = Invoke-ExecCombinedSetup -Request $Request -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::Forbidden)
        $script:KvWrites.Count | Should -Be 0
    }

    It 'declares CIPP.SuperAdmin.ReadWrite on Invoke-ExecCombinedSetupManual' {
        $Raw = Get-Content -Raw -Path $ManualPath
        $Raw | Should -Match '\.ROLE\s+CIPP\.SuperAdmin\.ReadWrite'
    }

    It 'writes supplied credentials to Key Vault via Invoke-ExecCombinedSetupManual' {
        $PrevStorage = $env:AzureWebJobsStorage
        $PrevAzurite = $env:NonLocalHostAzurite
        try {
            $env:AzureWebJobsStorage = 'DefaultEndpointsProtocol=https;AccountName=prod'
            $env:NonLocalHostAzurite = 'false'

            $Request = [pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'ExecCombinedSetupManual' }
                Headers = @{}
                Body    = [pscustomobject]@{
                    selectedOption    = 'Manual'
                    tenantId          = '11111111-1111-1111-1111-111111111111'
                    applicationId     = '22222222-2222-2222-2222-222222222222'
                    applicationSecret = 'new-secret'
                }
            }

            $Response = Invoke-ExecCombinedSetupManual -Request $Request -TriggerMetadata $null

            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            $script:KvWrites | Should -Contain 'tenantid'
            $script:KvWrites | Should -Contain 'applicationid'
            $script:KvWrites | Should -Contain 'applicationsecret'
        } finally {
            $env:AzureWebJobsStorage = $PrevStorage
            $env:NonLocalHostAzurite = $PrevAzurite
        }
    }
}
