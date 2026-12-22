BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    class HttpResponseContext { [int]$StatusCode; [object]$Body }
    $TypeAccelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $TypeAccelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Get-CippTable { param($tablename) @{ TableName = $tablename } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Remove-CIPPAzDataTableEntity { param($TableName, $Entity) }
    function Add-CIPPAzDataTableEntity { param($TableName, $Entity, [switch]$Force) }
    function Assert-CippVersion { param($CIPPVersion) [pscustomobject]@{ LocalCIPPVersion = $CIPPVersion; BackendVersions = @() } }
    function Get-CIPPFunctionAppResourceGroup { 'rg' }
    function Get-CIPPSiteHostname { param([switch]$IncludeStatus) [pscustomobject]@{ Hostnames = @('app.example'); Discovered = $true } }
    function Get-CIPPVersionHistory { @() }
    function Get-CIPPRunningImageTag { 'v6.1.43' }
    function Test-CippOffloadFunctionApp { param($SiteName) $SiteName -match '-(proc|auditlog|standards|usertasks)$' }

    . (Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-GetVersion.ps1' | Select-Object -First 1).FullName
}

Describe 'Invoke-GetVersion CleanupStale' {
    BeforeEach {
        $env:WEBSITE_SITE_NAME = 'cippbefno'
        $env:CIPPRootPath = Join-Path $TestDrive 'cipp'
        New-Item -ItemType Directory -Path $env:CIPPRootPath -Force | Out-Null
        Set-Content -Path (Join-Path $env:CIPPRootPath 'version_latest.txt') -Value "11.4.0`n"
        $script:Removed = [System.Collections.Generic.List[string]]::new()
        $script:Upserted = $null

        Mock Get-CIPPAzDataTableEntity {
            @(
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'cippbefno'; Version = '10.8.5' }
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'cippbefno-proc'; Version = '10.8.5' }
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'cippbefno-auditlog'; Version = '10.8.5' }
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'cippbefno-standards'; Version = '10.8.5' }
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'cippbefno-usertasks'; Version = '10.8.5' }
                [pscustomobject]@{ PartitionKey = 'Version'; RowKey = 'frontend'; Version = '11.4.0' }
            )
        }
        Mock Remove-CIPPAzDataTableEntity {
            param($TableName, $Entity)
            $script:Removed.Add([string]$Entity.RowKey)
        }
        Mock Add-CIPPAzDataTableEntity {
            param($TableName, $Entity, [switch]$Force)
            $script:Upserted = $Entity
        }
        Mock Assert-CippVersion { [pscustomobject]@{ LocalCIPPVersion = '11.4.0'; BackendVersions = @() } }
    }

    It 'does nothing when CleanupStale is absent (query true must not be compared as bool)' {
        $Request = [pscustomobject]@{
            query = [pscustomobject]@{ LocalVersion = '11.4.0' }
        }
        $null = Invoke-GetVersion -Request $Request -TriggerMetadata $null
        $script:Removed.Count | Should -Be 0
    }

    It 'removes offload Function App rows and refreshes the current site when CleanupStale=true' {
        $Request = [pscustomobject]@{
            query = [pscustomobject]@{ LocalVersion = '11.4.0'; CleanupStale = 'true' }
        }
        $null = Invoke-GetVersion -Request $Request -TriggerMetadata $null
        $script:Removed | Should -Contain 'cippbefno-proc'
        $script:Removed | Should -Contain 'cippbefno-auditlog'
        $script:Removed | Should -Contain 'cippbefno-standards'
        $script:Removed | Should -Contain 'cippbefno-usertasks'
        $script:Removed | Should -Not -Contain 'cippbefno'
        $script:Removed | Should -Not -Contain 'frontend'
        $script:Upserted.RowKey | Should -Be 'cippbefno'
        $script:Upserted.Version | Should -Be '11.4.0'
    }
}
