# Guarded-write helpers for ExecTenantCPVRefresh: cooldown, persistence, no-reset refresh, access.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) @{ Context = "stub-$TableName"; TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value".Replace("'", "''") }
    function Set-CIPPCPVConsent { param($TenantFilter, $APIName, $Headers, [bool]$ResetSP) }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $TenantFilter) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $TenantFilter) }
    function Set-CIPPSAMAdminRoles { param($TenantFilter) }
    function Write-LogMessage { param($message, $tenant, $tenantId, $API, $Sev, $Headers, $LogData) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    function Get-CippSamPermissions { param([switch]$NoDiff, [switch]$ManifestOnly, [switch]$SavedOnly) }
    function New-GraphGETRequest { param($uri, $tenantid, [switch]$skipTokenCache, [switch]$NoAuthCheck, [switch]$asApp) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Save-CIPPCPVTenantRow.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteCooldown.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Set-CIPPGuardedWriteCooldown.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Invoke-CIPPCPVNoResetRefresh.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GuardedWrite/Test-CIPPGuardedWriteRequest.ps1')

    $AuthDir = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication'
    $PrivateAuthDir = Join-Path $RepoRoot 'Modules/CIPPCore/Private/Authentication'
    function Get-CippApiClient { param($AppId) }
    function Test-IpInRange { param($IPAddress, $Range) $false }
    function Get-CippAccessScopeRule { param($Role) }
    function Get-CIPPRoleIPRanges { param($Roles) @('Any') }
    function Test-CIPPAccessUserRole { param($User) $User }
    function Resolve-CippImpersonation { param($User, $Request) [pscustomobject]@{ User = $User; Impersonating = $null; RealRoles = $User.userRoles } }
    function Expand-CIPPTenantGroups { param($TenantFilter) @() }
    . (Join-Path $AuthDir 'Test-CIPPAccess.ps1')
    . (Join-Path $AuthDir 'Test-CippRoleTenantScope.ps1')
    . (Join-Path $PrivateAuthDir 'Get-CippRequestIPAddress.ps1')
    . (Join-Path $PrivateAuthDir 'Find-CippBaseRole.ps1')

    $script:CustomerId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    $env:ApplicationID = '11111111-1111-1111-1111-111111111111'
    $env:TenantID = '99999999-9999-9999-9999-999999999999'
    $env:CIPPRootPath = $RepoRoot
}

Describe 'Save-CIPPCPVTenantRow' {
    BeforeEach {
        $script:Written = $null
        Mock Add-CIPPAzDataTableEntity { $script:Written = $Entity }
        Mock Get-CIPPTable { @{ Context = 'cpv' } }
    }

    It 'clears ConsentAttempts on success and carries LastResetUtc forward' {
        $Row = [pscustomobject]@{ ConsentAttempts = '3'; LastResetUtc = '2026-01-01T00:00:00.0000000Z' }
        $null = Save-CIPPCPVTenantRow -CustomerId $script:CustomerId -Status 'Success' -ConsentRow $Row -ConsentAttempted $true -Attempts 3 -ResetSP $false
        $script:Written.LastStatus | Should -Be 'Success'
        $script:Written.ConsentAttempts | Should -Be '0'
        $script:Written.LastResetUtc | Should -Be '2026-01-01T00:00:00.0000000Z'
        $script:Written.Tenant | Should -Be $script:CustomerId
        $script:Written.applicationId | Should -Be $env:ApplicationID
    }

    It 'increments ConsentAttempts when consent was attempted and failed' {
        $Row = [pscustomobject]@{ ConsentAttempts = '1' }
        $null = Save-CIPPCPVTenantRow -CustomerId $script:CustomerId -Status 'Failed' -FailureMessage 'boom' -ConsentRow $Row -ConsentAttempted $true -Attempts 1 -ResetSP $false
        $script:Written.LastStatus | Should -Be 'Failed'
        $script:Written.LastError | Should -Be 'boom'
        $script:Written.ConsentAttempts | Should -Be '2'
    }

    It 'sets LastResetUtc when ResetSP was true' {
        $null = Save-CIPPCPVTenantRow -CustomerId $script:CustomerId -Status 'Failed' -FailureMessage 'x' -ConsentRow $null -ConsentAttempted $true -Attempts 0 -ResetSP $true
        $script:Written.LastResetUtc | Should -Not -BeNullOrEmpty
        $script:Written.ConsentAttempts | Should -Be '1'
    }
}

Describe 'GuardedWriteCooldown table storage' {
    BeforeEach {
        $script:CooldownStore = @{}
        Mock Get-CIPPTable { @{ Context = 'cooldown' } }
        Mock Get-CIPPAzDataTableEntity {
            param($Context, $Filter)
            if ($script:CooldownStore.ContainsKey($Filter)) { return @($script:CooldownStore[$Filter]) }
            return @()
        }
        Mock Add-CIPPAzDataTableEntity {
            $Filter = "PartitionKey eq '$($Entity.PartitionKey)' and RowKey eq '$($Entity.RowKey)'"
            $script:CooldownStore[$Filter] = [pscustomobject]$Entity
        }
    }

    It 'allows the first execute and blocks a second within 10 minutes' {
        $First = Test-CIPPGuardedWriteCooldown -Endpoint 'ExecTenantCPVRefresh' -Tenant $script:CustomerId -CooldownMinutes 10
        $First.Ok | Should -BeTrue
        Set-CIPPGuardedWriteCooldown -Endpoint 'ExecTenantCPVRefresh' -Tenant $script:CustomerId
        $Second = Test-CIPPGuardedWriteCooldown -Endpoint 'ExecTenantCPVRefresh' -Tenant $script:CustomerId -CooldownMinutes 10
        $Second.Ok | Should -BeFalse
        $Second.StatusCode | Should -Be 429
        $Second.RetryAfter | Should -BeGreaterThan 0
    }

    It 'allows execute again after the cooldown window' {
        Set-CIPPGuardedWriteCooldown -Endpoint 'ExecTenantCPVRefresh' -Tenant $script:CustomerId
        $Filter = "PartitionKey eq 'ExecTenantCPVRefresh' and RowKey eq '$script:CustomerId'"
        $script:CooldownStore[$Filter] = [pscustomobject]@{
            PartitionKey = 'ExecTenantCPVRefresh'
            RowKey       = $script:CustomerId
            LastRunUtc   = ([datetime]::UtcNow.AddMinutes(-11).ToString('o'))
        }
        $Result = Test-CIPPGuardedWriteCooldown -Endpoint 'ExecTenantCPVRefresh' -Tenant $script:CustomerId -CooldownMinutes 10
        $Result.Ok | Should -BeTrue
    }
}

Describe 'Invoke-CIPPCPVNoResetRefresh' {
    BeforeEach {
        $script:ConsentCalls = [System.Collections.Generic.List[object]]::new()
        $script:Persisted = $null
        Mock Set-CIPPCPVConsent {
            $script:ConsentCalls.Add([pscustomobject]@{ ResetSP = [bool]$ResetSP })
            @('Successfully added CPV Application')
        }
        Mock Add-CIPPApplicationPermission { @('Added 1 Application permissions to CIPP-SAM') }
        Mock Add-CIPPDelegatedPermission { @('Added 1 Delegated permissions to CIPP-SAM') }
        Mock Set-CIPPSAMAdminRoles { @('Roles applied') }
        Mock Save-CIPPCPVTenantRow {
            $script:Persisted = [pscustomobject]@{
                CustomerId       = $CustomerId
                Status           = $Status
                FailureMessage   = $FailureMessage
                ConsentAttempted = $ConsentAttempted
                ResetSP          = $ResetSP
            }
            return @{ LastStatus = $Status }
        }
        Mock Write-LogMessage {}
    }

    It 'consents with ResetSP false only when the service principal is missing' {
        $Result = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow $null -ServicePrincipalMissing $true
        $script:ConsentCalls.Count | Should -Be 1
        $script:ConsentCalls[0].ResetSP | Should -BeFalse
        $Result.Status | Should -Be 'Success'
        $script:Persisted.ResetSP | Should -BeFalse
        $script:Persisted.ConsentAttempted | Should -BeTrue
    }

    It 'skips consent when the service principal already exists' {
        $Result = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow ([pscustomobject]@{ ConsentAttempts = '0' }) -ServicePrincipalMissing $false
        $script:ConsentCalls.Count | Should -Be 0
        $Result.Status | Should -Be 'Success'
        $script:Persisted.ConsentAttempted | Should -BeFalse
    }

    It 'marks Status Failed when a result matches ^Failed to' {
        Mock Add-CIPPApplicationPermission { @('Failed to grant abc to def: Insufficient privileges') }
        $Result = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow $null -ServicePrincipalMissing $false
        $Result.Status | Should -Be 'Failed'
        $Result.FailureMessage | Should -Match '^Failed to'
        $script:Persisted.Status | Should -Be 'Failed'
    }

    It 'does not count a service principal creation failure as a permission failure' {
        Mock Add-CIPPApplicationPermission { @('Failed to create service principal for abc') }
        $Result = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow $null -ServicePrincipalMissing $false
        $Result.Status | Should -Be 'Success'
    }

    It 'still pushes admin roles and records Failed when the application permission step throws' {
        Mock Add-CIPPApplicationPermission { throw 'Graph unavailable' }
        $Result = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow $null -ServicePrincipalMissing $false
        Should -Invoke Set-CIPPSAMAdminRoles -Times 1 -Exactly
        Should -Invoke Add-CIPPDelegatedPermission -Times 1 -Exactly
        $Result.Status | Should -Be 'Failed'
        $Result.FailureMessage | Should -Match 'Failed to apply application permissions: Graph unavailable'
        $script:Persisted.Status | Should -Be 'Failed'
    }

    It 'never calls Set-CIPPCPVConsent with ResetSP true' {
        $null = Invoke-CIPPCPVNoResetRefresh -CustomerId $script:CustomerId -DefaultDomainName 'contoso.onmicrosoft.com' -DisplayName 'Contoso' -ConsentRow $null -ServicePrincipalMissing $true
        @($script:ConsentCalls | Where-Object { $_.ResetSP -eq $true }).Count | Should -Be 0
    }
}

Describe 'ExecTenantCPVRefresh DefaultDryRun envelope' {
    BeforeEach { $script:CIPPGuardedWriteHits = [System.Collections.Generic.List[object]]::new() }

    It 'defaults omitted dryRun to preview when DefaultDryRun is set' {
        $Result = Test-CIPPGuardedWriteRequest -Request @{
            Body    = @{ tenantFilter = 'contoso.onmicrosoft.com'; ticketNumber = '3282130'; reason = 'repair' }
            Headers = @{}
        } -IsWrite -DefaultDryRun
        $Result.Ok | Should -BeTrue
        $Result.DryRun | Should -BeTrue
    }
}

Describe 'Test-CIPPAccess for Tenant.CPV.ReadWrite with literal AllowedTenants' {
    BeforeAll {
        $script:OriginalBaseRoles = $script:CIPPBaseRoles
        $script:CIPPBaseRoles = [pscustomobject]@{
            readonly   = [pscustomobject]@{ include = @('*.Read'); exclude = @('CIPP.SuperAdmin.*', 'CIPP.Admin.*', 'CIPP.AppSettings.*') }
            editor     = [pscustomobject]@{ include = @('*.Read', '*.ReadWrite'); exclude = @('CIPP.SuperAdmin.*', 'CIPP.Admin.*', 'CIPP.AppSettings.*', 'Tenant.Standards.ReadWrite', 'Tenant.CPV.ReadWrite') }
            admin      = [pscustomobject]@{ include = @('*'); exclude = @('CIPP.SuperAdmin.*') }
            superadmin = [pscustomobject]@{ include = @('*'); exclude = @() }
        }
        $script:CIPPFunctionPermissions = @{
            'Invoke-ExecTenantCPVRefresh' = @{ Role = 'Tenant.CPV.ReadWrite'; Functionality = 'Entrypoint' }
        }
        $script:T1 = [pscustomobject]@{ customerId = 'tenant-1'; defaultDomainName = 't1.example.com' }
        $script:T2 = [pscustomobject]@{ customerId = 'tenant-2'; defaultDomainName = 't2.example.com' }
        function Get-Tenants { param([switch]$IncludeErrors) @($script:T1, $script:T2) }
        function Get-CIPPRolePermissions {
            param([string]$RoleName)
            switch ($RoleName) {
                'cpv-t1' {
                    [pscustomobject]@{
                        Role             = 'cpv-t1'
                        Permissions      = @('Tenant.CPV.ReadWrite')
                        AllowedTenants   = @('tenant-1')
                        BlockedTenants   = @()
                        BlockedEndpoints = @()
                    }
                }
                default { throw "Role $RoleName not found." }
            }
        }

        function script:New-CpvAccessRequest {
            param([string[]]$Roles, [string]$Tenant)
            $Principal = @{ identityProvider = 'aad'; userId = 'u1'; userDetails = 'user@contoso.com'; userRoles = @($Roles) } | ConvertTo-Json -Compress
            [pscustomobject]@{
                Params  = @{ CIPPEndpoint = 'ExecTenantCPVRefresh' }
                Headers = @{ 'x-ms-client-principal' = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Principal)); 'x-forwarded-for' = '1.2.3.4' }
                Query   = @{ tenantFilter = $Tenant }
                Body    = @{}
            }
        }
    }

    AfterAll {
        $script:CIPPBaseRoles = $script:OriginalBaseRoles
    }

    It 'allows a custom role with literal AllowedTenants covering the target' {
        { Test-CIPPAccess -Request (New-CpvAccessRequest -Roles @('cpv-t1') -Tenant 't1.example.com') } | Should -Not -Throw
    }

    # Capture the denial rather than throwing a sentinel inside the try: a sentinel can satisfy
    # the regex, so a request that wrongly succeeds would still pass. A null denial fails here.
    It 'denies a custom role when the tenant is outside AllowedTenants' {
        $Denial = $null
        try {
            $null = Test-CIPPAccess -Request (New-CpvAccessRequest -Roles @('cpv-t1') -Tenant 't2.example.com')
        } catch {
            $Denial = $_.Exception.Message
        }
        $Denial | Should -Not -BeNullOrEmpty
        $Denial | Should -Match "don't include t2\.example\.com"
    }

    It 'denies editor because Tenant.CPV.ReadWrite is excluded' {
        $Denial = $null
        try {
            $null = Test-CIPPAccess -Request (New-CpvAccessRequest -Roles @('editor') -Tenant 't1.example.com')
        } catch {
            $Denial = $_.Exception.Message
        }
        $Denial | Should -Not -BeNullOrEmpty
        $Denial | Should -Match 'permission|Access|allowed|role'
    }

    It 'allows admin which is not excluded' {
        { Test-CIPPAccess -Request (New-CpvAccessRequest -Roles @('admin') -Tenant 't1.example.com') } | Should -Not -Throw
    }
}
