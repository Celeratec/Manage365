# Pester tests for Invoke-ExecTenantCPVRefresh — guarded single-tenant CPV refresh.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Administration/Tenant/Invoke-ExecTenantCPVRefresh.ps1'
    if (-not (Test-Path $FunctionPath)) { throw "Could not locate Invoke-ExecTenantCPVRefresh.ps1 at $FunctionPath" }

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
        [hashtable]$Headers
    }
    $Accelerators = [PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ('HttpStatusCode' -as [type])) {
        $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }

    function Test-CIPPGuardedWriteRequest { param($Request, [switch]$IsWrite, [switch]$DefaultDryRun) }
    function Add-CIPPGuardedWriteAudit { param($Endpoint, $Tenant, $Ticket, $Caller, $Request, $Before, $After, [bool]$DryRun, $Result) 'audit-id' }
    function Get-Tenants { param($TenantFilter, [switch]$IncludeErrors, [switch]$IncludeAll) }
    function Get-CIPPCPVTenantState { param($CustomerId) }
    function Invoke-CIPPCPVNoResetRefresh { param($CustomerId, $DefaultDomainName, $DisplayName, $ConsentRow, [bool]$ServicePrincipalMissing, $Headers) }
    function Test-CIPPGuardedWriteCooldown { param($Endpoint, $Tenant, [int]$CooldownMinutes) }
    function Set-CIPPGuardedWriteCooldown { param($Endpoint, $Tenant) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function Set-CIPPCPVConsent { param($TenantFilter, $APIName, $Headers, [bool]$ResetSP) }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $TenantFilter) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $TenantFilter) }
    function Set-CIPPSAMAdminRoles { param($TenantFilter) }

    . $FunctionPath

    $script:CustomerId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    $env:ApplicationID = '11111111-1111-1111-1111-111111111111'
    $env:TenantID = '99999999-9999-9999-9999-999999999999'

    function New-CpvRequest {
        param(
            [hashtable]$Body = @{},
            [hashtable]$Query = @{},
            [switch]$OmitDryRun
        )
        $RequestBody = [ordered]@{
            tenantFilter = 'contoso.onmicrosoft.com'
            ticketNumber = '3282130'
            reason       = 'ticket 3282130 repair CPV'
            dryRun       = $true
        }
        foreach ($Key in $Body.Keys) {
            if ($null -eq $Body[$Key] -and $RequestBody.Contains($Key)) { $RequestBody.Remove($Key) }
            else { $RequestBody[$Key] = $Body[$Key] }
        }
        if ($OmitDryRun) { $null = $RequestBody.Remove('dryRun') }
        [pscustomobject]@{
            Body    = [pscustomobject]$RequestBody
            Query   = [pscustomobject]$Query
            Headers = @{ 'x-ms-client-principal-name' = 'tech@example.com' }
            Params  = @{ CIPPEndpoint = 'ExecTenantCPVRefresh' }
        }
    }

    function New-Gate {
        param([bool]$WhatIf = $true, [string]$Reason = 'ticket 3282130 repair CPV', [string]$Tenant = 'contoso.onmicrosoft.com')
        [pscustomobject]@{
            Ok         = $true
            StatusCode = 200
            Tenant     = $Tenant
            Ticket     = '3282130'
            WhatIf     = $WhatIf
            DryRun     = $WhatIf
            Reason     = $Reason
            Caller     = 'tech@example.com'
        }
    }

    function New-Tenant {
        param(
            [string]$CustomerId = $script:CustomerId,
            [string]$Domain = 'contoso.onmicrosoft.com',
            [string]$Privilege = 'granularDelegatedAdminPrivileges'
        )
        [pscustomobject]@{
            customerId               = $CustomerId
            defaultDomainName        = $Domain
            displayName              = 'Contoso'
            delegatedPrivilegeStatus = $Privilege
        }
    }

    function New-Before {
        param([bool]$SpExists = $true)
        [pscustomobject]@{
            CpvTenantRow           = [pscustomobject]@{ Tenant = $script:CustomerId; applicationId = $env:ApplicationID; LastStatus = 'Success'; ConsentAttempts = '0' }
            ServicePrincipalExists = $SpExists
            ServicePrincipal       = if ($SpExists) { [pscustomobject]@{ id = 'sp-1'; appId = $env:ApplicationID } } else { $null }
            MissingAppRoles        = @()
            DirectoryRoles         = @([pscustomobject]@{ displayName = 'Directory Readers'; roleTemplateId = '88d8e3e3-8f55-4a1e-953a-9b9898b8876b' })
        }
    }
}

Describe 'Invoke-ExecTenantCPVRefresh' {
    BeforeEach {
        $script:ConsentCalls = [System.Collections.Generic.List[object]]::new()
        $script:WriteCalls = [System.Collections.Generic.List[string]]::new()
        $script:AuditCalls = [System.Collections.Generic.List[object]]::new()
        $script:CooldownSet = $false
        $script:RefreshCalled = $false

        Mock Test-CIPPGuardedWriteRequest { New-Gate -WhatIf $true }
        Mock Add-CIPPGuardedWriteAudit {
            $script:AuditCalls.Add([pscustomobject]@{ Tenant = $Tenant; Result = $Result; DryRun = $DryRun })
            'audit-id'
        }
        Mock Get-Tenants { New-Tenant }
        Mock Get-CIPPCPVTenantState { New-Before }
        Mock Invoke-CIPPCPVNoResetRefresh {
            $script:RefreshCalled = $true
            [pscustomobject]@{ Results = @('Added 1 Application permissions'); Status = 'Success'; FailureMessage = $null; ConsentAttempted = $false; ResetSP = $false }
        }
        Mock Test-CIPPGuardedWriteCooldown { [pscustomobject]@{ Ok = $true; StatusCode = 200 } }
        Mock Set-CIPPGuardedWriteCooldown { $script:CooldownSet = $true }
        Mock Write-LogMessage {}
        Mock Set-CIPPCPVConsent {
            $script:ConsentCalls.Add([pscustomobject]@{ ResetSP = [bool]$ResetSP })
            @('Successfully added CPV Application')
        }
        Mock Add-CIPPApplicationPermission { $script:WriteCalls.Add('App'); @('Added 1 Application permissions') }
        Mock Add-CIPPDelegatedPermission { $script:WriteCalls.Add('Delegated'); @('Added 1 Delegated permissions') }
        Mock Set-CIPPSAMAdminRoles { $script:WriteCalls.Add('SAM'); @('Roles ok') }
    }

    Context 'ticket and dryRun validation' {
        It 'returns the gate failure when ticketNumber is invalid' {
            Mock Test-CIPPGuardedWriteRequest {
                [pscustomobject]@{ Ok = $false; StatusCode = 400; Message = 'ticketNumber must be 6 to 8 digits.' }
            }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ ticketNumber = '12' }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Status | Should -Be 'Failed'
            $Response.Body.Results | Should -Match 'ticketNumber'
            $script:RefreshCalled | Should -BeFalse
        }

        It 'defaults omitted dryRun to preview via DefaultDryRun' {
            Mock Test-CIPPGuardedWriteRequest {
                param($Request, [switch]$IsWrite, [switch]$DefaultDryRun)
                $DefaultDryRun.IsPresent | Should -BeTrue
                New-Gate -WhatIf $true
            }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -OmitDryRun) -TriggerMetadata $null
            $Response.Body.Status | Should -Be 'DryRun'
            $script:RefreshCalled | Should -BeFalse
        }

        It 'requires reason' {
            Mock Test-CIPPGuardedWriteRequest { New-Gate -WhatIf $true -Reason '' }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ reason = $null }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'reason'
            $script:AuditCalls.Count | Should -BeGreaterThan 0
        }
    }

    Context 'dryRun performs zero writes' {
        It 'returns Before and WhatIfPlan without calling refresh helpers' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            $Response.Body.Status | Should -Be 'DryRun'
            $Response.Body.Before.ServicePrincipalExists | Should -BeTrue
            $Response.Body.WhatIfPlan.Count | Should -BeGreaterThan 0
            $Response.Body.AuditId | Should -Be 'audit-id'
            $script:RefreshCalled | Should -BeFalse
            $script:CooldownSet | Should -BeFalse
            $script:ConsentCalls.Count | Should -Be 0
            $script:WriteCalls.Count | Should -Be 0
        }
    }

    Context 'ResetSP refused' {
        It 'returns 400 when ResetSP is in the body and never forwards it' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ ResetSP = $true; dryRun = $false }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Status | Should -Be 'Failed'
            $Response.Body.Results | Should -Match 'ResetSP'
            $script:RefreshCalled | Should -BeFalse
            $script:ConsentCalls.Count | Should -Be 0
            $script:AuditCalls.Count | Should -BeGreaterThan 0
        }

        It 'returns 400 when reset is in the query string' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Query @{ reset = '1' }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'reset'
            $script:RefreshCalled | Should -BeFalse
        }

        It 'returns 400 when resetSP is present even if false' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ resetSP = $false }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $script:RefreshCalled | Should -BeFalse
        }
    }

    Context 'tenant refusals' {
        It 'refuses AllTenants' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ tenantFilter = 'AllTenants' }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'AllTenants'
            $script:AuditCalls.Count | Should -BeGreaterThan 0
        }

        It 'refuses tenant-group selectors' {
            $Group = [pscustomobject]@{ type = 'Group'; value = 'group-1'; label = 'VIP' }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ tenantFilter = $Group }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'group'
        }

        It 'refuses PartnerTenant' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ tenantFilter = 'PartnerTenant' }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'partner'
        }

        It 'refuses the partner tenant id' {
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ tenantFilter = $env:TenantID }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'partner'
        }

        It 'refuses unknown tenants' {
            Mock Get-Tenants { $null }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::NotFound)
            $Response.Body.Results | Should -Match 'not found'
        }

        It 'refuses directTenant privilege' {
            Mock Get-Tenants { New-Tenant -Privilege 'directTenant' }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
            $Response.Body.Results | Should -Match 'directTenant'
        }
    }

    Context 'execute path' {
        It 'calls no-reset refresh and returns Results Status AuditId Before After WhatIfPlan' {
            Mock Test-CIPPGuardedWriteRequest { New-Gate -WhatIf $false }
            Mock Get-CIPPCPVTenantState { New-Before -SpExists $true }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ dryRun = $false }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
            $Response.Body.Status | Should -Be 'Success'
            $Response.Body.AuditId | Should -Be 'audit-id'
            $Response.Body.Before | Should -Not -BeNullOrEmpty
            $Response.Body.After | Should -Not -BeNullOrEmpty
            $Response.Body.WhatIfPlan | Should -Not -BeNullOrEmpty
            $Response.Body.Results | Should -Not -BeNullOrEmpty
            $script:RefreshCalled | Should -BeTrue
            $script:CooldownSet | Should -BeTrue
        }

        It 'surfaces Failed when the refresh reports Failed to' {
            Mock Test-CIPPGuardedWriteRequest { New-Gate -WhatIf $false }
            Mock Invoke-CIPPCPVNoResetRefresh {
                $script:RefreshCalled = $true
                [pscustomobject]@{
                    Results          = @('Failed to grant role-id to resource-id: Insufficient privileges')
                    Status           = 'Failed'
                    FailureMessage   = 'Failed to grant role-id to resource-id: Insufficient privileges'
                    ConsentAttempted = $false
                    ResetSP          = $false
                }
            }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ dryRun = $false }) -TriggerMetadata $null
            $Response.Body.Status | Should -Be 'Failed'
            $Response.Body.Results | Should -Match '^Failed to'
            $script:AuditCalls[-1].Result | Should -Be 'Failed'
        }

        It 'honours the 10-minute cooldown on execute' {
            Mock Test-CIPPGuardedWriteRequest { New-Gate -WhatIf $false }
            Mock Test-CIPPGuardedWriteCooldown {
                [pscustomobject]@{ Ok = $false; StatusCode = 429; RetryAfter = 480; Message = 'A CPV refresh for this tenant ran recently. Wait 480 seconds and try again.' }
            }
            $Response = Invoke-ExecTenantCPVRefresh -Request (New-CpvRequest -Body @{ dryRun = $false }) -TriggerMetadata $null
            $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::TooManyRequests)
            $Response.Headers['Retry-After'] | Should -Be '480'
            $script:RefreshCalled | Should -BeFalse
            $script:CooldownSet | Should -BeFalse
            $script:AuditCalls.Count | Should -BeGreaterThan 0
        }
    }
}
