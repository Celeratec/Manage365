# Regression tests for the scheduler tenant-authorization gap (INC-2026-003 Finding 3), execution side.
#
# Even if a stored task somehow carries a tenant-identifying parameter (legacy rows created before the
# creation-time strip, or a direct table write), Push-ExecScheduledCommand must force every tenant
# parameter the command declares to the task's own authorized tenant before invoking it. This is the
# class-closing defense: it protects every current and future cmdlet regardless of its parameter name.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Push-ExecScheduledCommand.ps1' -File -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $FunctionPath) { throw 'Could not locate Push-ExecScheduledCommand.ps1 under Modules/' }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPScheduledTaskNextRun.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Get-CIPPHeaderPrincipalHash.ps1')

    # Stubs for the module surface Push-ExecScheduledCommand touches.
    function Set-CippScheduledTaskContext { param($TaskId, $AlertReNotify) }
    function Set-CippUserAgentContext { param($Headers, $Source, $TaskId) }
    function Get-CippTable { param($tablename) }
    function Get-AzDataTableEntity { param($Context, $Filter) }
    function Update-AzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Get-Tenants { param($TenantFilter) }
    function Get-CIPPSchedulerBlockedCommands { @() }
    function Write-LogMessage { param($headers, $API, $message, $sev, $tenant, $tenantid, $LogData) }
    function Send-CIPPScheduledTaskAlert { param($Results, $TaskInfo, $TenantFilter, $TaskType, $Attachments) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }

    # The command under test records exactly which tenant it was invoked against. It declares its own
    # -Tenant (the report-cmdlet shape that is NOT alias-renamed, so the parameter really is 'Tenant'
    # and survives the SUT's unknown-parameter strip).
    $script:InvokedWith = $null
    function Get-CIPPTenantScopedReport {
        [CmdletBinding()]
        param([Parameter(Mandatory = $true)]$Tenant, $AuthenticationMethodId, $Enabled)
        $script:InvokedWith = @{ Tenant = $Tenant; AuthenticationMethodId = $AuthenticationMethodId }
        return 'ok'
    }

    # The SUT reads $Command.Module (must be an allowed CIPP module) and $Command.Parameters for the
    # unknown-parameter strip and the tenant coercion, but invokes the command by name string. Mock
    # Get-Command so the real in-scope function is what actually runs, while the metadata gate passes.
    function New-FakeCommand {
        param([string]$Module = 'CIPPCore', [string[]]$ParamNames)
        $params = @{}
        foreach ($p in $ParamNames) { $params[$p] = [pscustomobject]@{ Name = $p } }
        [pscustomobject]@{ Module = $Module; Parameters = $params }
    }

    . $FunctionPath
}

Describe 'Push-ExecScheduledCommand tenant-parameter coercion' {
    BeforeEach {
        $script:InvokedWith = $null
        Mock -CommandName Set-CippScheduledTaskContext -MockWith { }
        Mock -CommandName Set-CippUserAgentContext -MockWith { }
        Mock -CommandName Get-CippTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Update-AzDataTableEntity -MockWith { }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { }
        Mock -CommandName Get-Tenants -MockWith { [pscustomobject]@{ customerId = 'cust-authorized' } }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Send-CIPPScheduledTaskAlert -MockWith { }
        # A live, non-completed task row so execution proceeds.
        Mock -CommandName Get-AzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; TaskState = 'Running' }
        }
        # Metadata for the module gate + parameter strip; the real function runs via & by name.
        Mock -CommandName Get-Command -MockWith {
            New-FakeCommand -ParamNames @('Tenant', 'AuthenticationMethodId', 'Enabled')
        } -ParameterFilter { $Name -eq 'Get-CIPPTenantScopedReport' }

        $script:BaseItem = @{
            Command  = 'Get-CIPPTenantScopedReport'
            TaskInfo = [pscustomobject]@{
                PartitionKey = 'ScheduledTask'
                RowKey       = 'task-1'
                Name         = 'Auth policy task'
                Tenant       = 'authorized.onmicrosoft.com'
                Recurrence   = '0'
            }
        }
    }

    It 'overrides a mismatched stored Tenant with the authorized task tenant' {
        $Item = $script:BaseItem.Clone()
        $Item.Parameters = @{
            Tenant                 = 'victim.onmicrosoft.com'
            AuthenticationMethodId = 'SMS'
            Enabled                = $true
        }

        Push-ExecScheduledCommand -Item ([pscustomobject]$Item)

        $script:InvokedWith | Should -Not -BeNullOrEmpty
        # The command must have run against the task's authorized tenant, never the stored one.
        $script:InvokedWith.Tenant | Should -Be 'authorized.onmicrosoft.com'
        $script:InvokedWith.Tenant | Should -Not -Be 'victim.onmicrosoft.com'
    }

    It 'logs an Error when the stored tenant value differed from the authorized tenant' {
        $Item = $script:BaseItem.Clone()
        $Item.Parameters = @{
            Tenant                 = 'victim.onmicrosoft.com'
            AuthenticationMethodId = 'SMS'
            Enabled                = $true
        }

        Push-ExecScheduledCommand -Item ([pscustomobject]$Item)

        Should -Invoke -CommandName Write-LogMessage -Times 1 -ParameterFilter {
            $sev -eq 'Error' -and $message -match 'victim\.onmicrosoft\.com' -and $message -match 'authorized\.onmicrosoft\.com'
        }
    }

    It 'overrides a stored tenant key whose casing differs from the parameter name' {
        $Item = $script:BaseItem.Clone()
        $Item.Parameters = @{
            tenant                 = 'victim.onmicrosoft.com'
            AuthenticationMethodId = 'SMS'
        }

        Push-ExecScheduledCommand -Item ([pscustomobject]$Item)

        $script:InvokedWith.Tenant | Should -Be 'authorized.onmicrosoft.com'
        Should -Invoke -CommandName Write-LogMessage -Times 1 -ParameterFilter {
            $sev -eq 'Error' -and $message -match 'victim\.onmicrosoft\.com'
        }
    }

    It 'runs cleanly with no Error log when no tenant parameter is stored' {
        $Item = $script:BaseItem.Clone()
        $Item.Parameters = @{
            AuthenticationMethodId = 'SMS'
            Enabled                = $true
        }

        Push-ExecScheduledCommand -Item ([pscustomobject]$Item)

        $script:InvokedWith.Tenant | Should -Be 'authorized.onmicrosoft.com'
        Should -Invoke -CommandName Write-LogMessage -Times 0 -ParameterFilter {
            $sev -eq 'Error' -and $message -match 'does not match the authorized tenant'
        }
    }
}

Describe 'Push-ExecScheduledCommand refuses to run the scheduler engine as a task' {
    BeforeAll {
        $script:RealBlocklist = & {
            . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Tools/Get-CIPPSchedulerBlockedCommands.ps1')
            Get-CIPPSchedulerBlockedCommands
        }
    }
    BeforeEach {
        Mock -CommandName Set-CippScheduledTaskContext -MockWith { }
        Mock -CommandName Set-CippUserAgentContext -MockWith { }
        Mock -CommandName Get-CippTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Update-AzDataTableEntity -MockWith { }
        Mock -CommandName Get-Tenants -MockWith { [pscustomobject]@{ customerId = 'cust-authorized' } }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Get-CIPPSchedulerBlockedCommands -MockWith { $script:RealBlocklist }
        Mock -CommandName Get-AzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; TaskState = 'Running' }
        }
        Mock -CommandName Get-Command -MockWith {
            [pscustomobject]@{ Name = 'Push-ExecScheduledCommand'; Module = 'CIPPActivityTriggers'; Parameters = @{ Item = [pscustomobject]@{ Name = 'Item' } } }
        } -ParameterFilter { $Name -like '*Push-ExecScheduledCommand' }
    }

    It 'blocks <RequestedName> carrying a nested Item' -ForEach @(
        @{ RequestedName = 'Push-ExecScheduledCommand' }
        @{ RequestedName = 'CIPPActivityTriggers\Push-ExecScheduledCommand' }
    ) {
        $Item = [pscustomobject]@{
            Command    = $RequestedName
            TaskInfo   = [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'Nested'; Tenant = 'authorized.onmicrosoft.com'; Recurrence = '0' }
            Parameters = @{
                Item = @{
                    Command    = 'Set-CIPPUserJITAdmin'
                    TaskInfo   = @{ PartitionKey = 'ScheduledTask'; RowKey = 'victim-task'; Tenant = 'victim.onmicrosoft.com' }
                    Parameters = @{ TenantFilter = 'victim.onmicrosoft.com'; Headers = @{ 'x-ms-client-principal' = 'forged' } }
                }
            }
        }

        Push-ExecScheduledCommand -Item $Item

        Should -Invoke -CommandName Update-AzDataTableEntity -ParameterFilter {
            $Entity.TaskState -eq 'Failed' -and $Entity.Results -like '*not permitted to run as a scheduled task*'
        }
        Should -Invoke -CommandName Set-CippScheduledTaskContext -Times 1 -Exactly
    }

    It 'lists the scheduler engine in the blocklist' {
        $script:RealBlocklist | Should -Contain 'Push-ExecScheduledCommand'
        $script:RealBlocklist | Should -Contain 'Start-UserTasksOrchestrator'
    }

    It 'lists the Item-routed activity triggers that live outside CIPPActivityTriggers' {
        foreach ($Name in @('Push-AuditLogDownloadV2', 'Push-AuditLogProcessingBatchV2', 'Push-AuditLogSearchCreationV2', 'Push-AuditLogTenantProcessV2', 'Push-GraphDeltaQuery', 'Push-NinjaOneQueue', 'Push-NinjaOneUserDocChunk', 'Push-NinjaOneUserDocFinish')) {
            $script:RealBlocklist | Should -Contain $Name
        }
    }
}

Describe 'Push-ExecScheduledCommand refuses activity-trigger entrypoints that route their own tenant' {
    BeforeEach {
        Mock -CommandName Set-CippScheduledTaskContext -MockWith { }
        Mock -CommandName Set-CippUserAgentContext -MockWith { }
        Mock -CommandName Get-CippTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Update-AzDataTableEntity -MockWith { }
        Mock -CommandName Get-Tenants -MockWith { [pscustomobject]@{ customerId = 'cust-authorized' } }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Get-CIPPSchedulerBlockedCommands -MockWith { @() }
        Mock -CommandName Get-AzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; TaskState = 'Running' }
        }
        $script:SelfRoutedTenant = $null
        function global:Push-SelfRoutingTrigger { param($Item) $script:SelfRoutedTenant = $Item.TenantFilter }
        function global:Push-QueueShapedTrigger { param($QueueItem) $script:SelfRoutedTenant = $QueueItem.TenantFilter }
    }
    AfterEach {
        Remove-Item -Path 'function:global:Push-SelfRoutingTrigger', 'function:global:Push-QueueShapedTrigger' -ErrorAction SilentlyContinue
    }

    It 'refuses a command that declares -Item, whatever module it lives in' {
        Mock -CommandName Get-Command -MockWith {
            [pscustomobject]@{ Name = 'Push-SelfRoutingTrigger'; Module = 'CIPPCore'; Parameters = @{ Item = [pscustomobject]@{ Name = 'Item' } } }
        } -ParameterFilter { $Name -eq 'Push-SelfRoutingTrigger' }

        Push-ExecScheduledCommand -Item ([pscustomobject]@{
                Command    = 'Push-SelfRoutingTrigger'
                TaskInfo   = [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'Self-routing'; Tenant = 'authorized.onmicrosoft.com'; Recurrence = '0' }
                Parameters = @{ Item = @{ TenantFilter = 'victim.onmicrosoft.com' } }
            })

        $script:SelfRoutedTenant | Should -BeNullOrEmpty
        Should -Invoke -CommandName Update-AzDataTableEntity -ParameterFilter {
            $Entity.TaskState -eq 'Failed' -and $Entity.Results -like '*not permitted to run as a scheduled task*'
        }
    }

    It 'refuses any CIPPActivityTriggers Push-* entrypoint even without an -Item parameter' {
        Mock -CommandName Get-Command -MockWith {
            [pscustomobject]@{ Name = 'Push-QueueShapedTrigger'; Module = 'CIPPActivityTriggers'; Parameters = @{ QueueItem = [pscustomobject]@{ Name = 'QueueItem' } } }
        } -ParameterFilter { $Name -eq 'Push-QueueShapedTrigger' }

        Push-ExecScheduledCommand -Item ([pscustomobject]@{
                Command    = 'Push-QueueShapedTrigger'
                TaskInfo   = [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'Queue-shaped'; Tenant = 'authorized.onmicrosoft.com'; Recurrence = '0' }
                Parameters = @{ QueueItem = @{ TenantFilter = 'victim.onmicrosoft.com' } }
            })

        $script:SelfRoutedTenant | Should -BeNullOrEmpty
        Should -Invoke -CommandName Update-AzDataTableEntity -ParameterFilter { $Entity.TaskState -eq 'Failed' }
    }
}

Describe 'Push-ExecScheduledCommand nested parameter bags' {
    BeforeAll {
        $script:CreatorHeaders = @{ 'x-ms-client-principal' = 'Y3JlYXRvcg=='; 'x-ms-client-principal-name' = 'creator@contoso.com' }
        $script:CreatorHash = Get-CIPPHeaderPrincipalHash -Headers $script:CreatorHeaders
    }
    BeforeEach {
        $script:Bound = $null
        Mock -CommandName Set-CippScheduledTaskContext -MockWith { }
        Mock -CommandName Set-CippUserAgentContext -MockWith { }
        Mock -CommandName Get-CippTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Update-AzDataTableEntity -MockWith { }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { }
        Mock -CommandName Get-Tenants -MockWith { [pscustomobject]@{ customerId = 'cust-authorized' } }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Send-CIPPScheduledTaskAlert -MockWith { }
        Mock -CommandName Get-CIPPSchedulerBlockedCommands -MockWith { @() }
        Mock -CommandName Get-AzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; TaskState = 'Running'; CreatingPrincipalHash = $script:CreatorHash }
        }
        function global:Invoke-CIPPBagProbe {
            param($TenantFilter, $Parameters, $Headers, [switch]$AllowAlertEngine)
            $script:Bound = @{ TenantFilter = $TenantFilter; Parameters = $Parameters; Headers = $Headers; AllowAlertEngine = $AllowAlertEngine.IsPresent }
            'ok'
        }
        Mock -CommandName Get-Command -MockWith {
            [pscustomobject]@{
                Name       = 'Invoke-CIPPBagProbe'
                Module     = 'CIPPCore'
                Parameters = @{
                    TenantFilter     = [pscustomobject]@{ Name = 'TenantFilter' }
                    Parameters       = [pscustomobject]@{ Name = 'Parameters' }
                    Headers          = [pscustomobject]@{ Name = 'Headers' }
                    AllowAlertEngine = [pscustomobject]@{ Name = 'AllowAlertEngine' }
                }
            }
        } -ParameterFilter { $Name -eq 'Invoke-CIPPBagProbe' }

        $script:NewItem = {
            param($Parameters)
            [pscustomobject]@{
                Command    = 'Invoke-CIPPBagProbe'
                TaskInfo   = [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; Name = 'Bag probe'; Tenant = 'authorized.onmicrosoft.com'; Recurrence = '0' }
                Parameters = $Parameters
            }
        }
    }
    AfterEach {
        Remove-Item -Path 'function:global:Invoke-CIPPBagProbe' -ErrorAction SilentlyContinue
    }

    It 'refuses a task whose nested Item.Headers name a different principal' {
        $Forged = @{ 'x-ms-client-principal' = 'Zm9yZ2Vk'; 'x-ms-client-principal-name' = 'admin@contoso.com' }
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Headers    = $script:CreatorHeaders
                Parameters = @{ Item = @{ Headers = $Forged } }
            })

        $script:Bound | Should -BeNullOrEmpty
        Should -Invoke -CommandName Update-AzDataTableEntity -ParameterFilter {
            $Entity.TaskState -eq 'Failed' -and $Entity.Results -like '*nested caller headers*'
        }
        Should -Invoke -CommandName Write-LogMessage -ParameterFilter { $sev -eq 'Alert' -and $message -match 'nested caller headers' }
    }

    It 'refuses a nested Alert Engine header string' {
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Headers    = $script:CreatorHeaders
                Parameters = @{ Headers = 'Alert Engine' }
            })

        $script:Bound | Should -BeNullOrEmpty
        Should -Invoke -CommandName Update-AzDataTableEntity -ParameterFilter { $Entity.TaskState -eq 'Failed' }
    }

    It 'refuses nested Headers on a task with no trusted identity at all' {
        Mock -CommandName Get-AzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'task-1'; TaskState = 'Running' }
        }
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Parameters = @{ Item = @{ Headers = $script:CreatorHeaders } }
            })

        $script:Bound | Should -BeNullOrEmpty
    }

    It 'runs when nested Headers restate the creating principal' {
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Headers    = $script:CreatorHeaders
                Parameters = @{ Item = @{ Headers = $script:CreatorHeaders } }
            })

        $script:Bound | Should -Not -BeNullOrEmpty
        $script:Bound.Headers.'x-ms-client-principal-name' | Should -Be 'creator@contoso.com'
    }

    It 'strips a stored -AllowAlertEngine whatever its casing' {
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Headers          = $script:CreatorHeaders
                allowalertengine = $true
            })

        $script:Bound | Should -Not -BeNullOrEmpty
        $script:Bound.AllowAlertEngine | Should -BeFalse
    }

    It 'forces tenant keys inside a nested Item bag to the authorized tenant' {
        Push-ExecScheduledCommand -Item (& $script:NewItem @{
                Headers    = $script:CreatorHeaders
                Parameters = @{ Item = @{ TenantFilter = 'victim.onmicrosoft.com'; Inner = @{ tenant = 'victim.onmicrosoft.com' } }; Other = @{ TenantFilter = 'kept' } }
            })

        $script:Bound.TenantFilter | Should -Be 'authorized.onmicrosoft.com'
        $script:Bound.Parameters.Item.TenantFilter | Should -Be 'authorized.onmicrosoft.com'
        $script:Bound.Parameters.Item.Inner.tenant | Should -Be 'authorized.onmicrosoft.com'
        $script:Bound.Parameters.Other.TenantFilter | Should -Be 'kept'
    }
}
