# Callers that pass the task or its Parameters as a hashtable must be stored the same as a
# [pscustomobject]: a future ScheduledTime kept as a Unix-time string, and the real parameter keys.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $RepoRoot 'Modules/CIPPCore/Public/Add-CIPPScheduledTask.ps1'
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPScheduledTaskNextRun.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Get-CIPPHeaderPrincipalHash.ps1')

    function Get-CIPPTable { param($TableName) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Add-CippQueueMessage { param($Cmdlet, $Parameters) }
    function Get-CIPPSchedulerBlockedCommands { @() }
    function Resolve-CIPPCommand { param($Name) }
    function Get-NormalizedError { param($Message) $Message }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $tenant, $tenantid, $LogData) }

    . $FunctionPath

    $script:Future = [string][int64]([DateTimeOffset]::UtcNow.AddDays(30).ToUnixTimeSeconds())
}

Describe 'Add-CIPPScheduledTask hashtable input' {
    BeforeEach {
        $script:CapturedEntity = $null
        Mock -CommandName Get-CIPPTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName Add-CIPPAzDataTableEntity -MockWith { $script:CapturedEntity = $Entity }
        Mock -CommandName Resolve-CIPPCommand -MockWith { [pscustomobject]@{ Name = $Name; ModuleName = 'CIPPCore' } }
    }

    It 'keeps a future ScheduledTime from a hashtable task' {
        Add-CIPPScheduledTask -Task @{
            Name          = 'Hashtable task'
            Command       = @{ value = 'Write-LogMessage' }
            TenantFilter  = 'contoso.onmicrosoft.com'
            Parameters    = [pscustomobject]@{ message = 'hi' }
            ScheduledTime = $script:Future
        }

        $script:CapturedEntity.ScheduledTime | Should -BeOfType [string]
        $script:CapturedEntity.ScheduledTime | Should -Be $script:Future
    }

    It 'stores the keys of hashtable Parameters' {
        Add-CIPPScheduledTask -Task ([pscustomobject]@{
                Name          = 'Hashtable parameters'
                Command       = @{ value = 'Write-LogMessage' }
                TenantFilter  = 'contoso.onmicrosoft.com'
                Parameters    = @{ message = 'hi'; Sev = 'Info' }
                ScheduledTime = $script:Future
            })

        $Stored = $script:CapturedEntity.Parameters | ConvertFrom-Json -AsHashtable
        $Stored.Keys | Sort-Object | Should -Be @('message', 'Sev')
        $Stored.message | Should -Be 'hi'
    }

    It 'stores ScheduledTime as a string when re-queuing with RunNow' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'abc'; Name = 'Existing'; ScheduledTime = $script:Future; TaskState = 'Completed' }
        }
        Mock -CommandName Add-CippQueueMessage -MockWith { $true }

        Add-CIPPScheduledTask -RunNow -RowKey 'abc'

        $script:CapturedEntity.ScheduledTime | Should -BeOfType [string]
        [int64]$script:CapturedEntity.ScheduledTime | Should -BeLessThan ([int64]$script:Future)
    }

    It 'keeps a recurring task on its slots when re-queuing with RunNow' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'abc'; Name = 'Existing'; ScheduledTime = $script:Future; Recurrence = '1h'; TaskState = 'Planned' }
        }
        Mock -CommandName Add-CippQueueMessage -MockWith { $true }

        Add-CIPPScheduledTask -RunNow -RowKey 'abc'

        $Stored = [int64]$script:CapturedEntity.ScheduledTime
        $Stored | Should -BeLessOrEqual ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
        (([int64]$script:Future - $Stored) % 3600) | Should -Be 0
    }

    Context 're-running a task that carries its author''s identity' {
        BeforeEach {
            # Non-secret fixture blobs (not real EasyAuth tokens) so pre-commit scanners stay quiet.
            $script:Author = @{ 'x-ms-client-principal' = 'test-author-principal'; 'x-ms-client-principal-name' = 'author@contoso.com' }
            $script:Rerunner = @{ 'x-ms-client-principal' = 'test-rerunner-principal'; 'x-ms-client-principal-name' = 'rerunner@contoso.com' }
            $script:AuthorHash = Get-CIPPHeaderPrincipalHash -Headers $script:Author
            $script:AuthorParameters = @{ UserID = 'victim@contoso.com'; Headers = $script:Author } | ConvertTo-Json -Compress
            Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
                [pscustomobject]@{ PartitionKey = 'ScheduledTask'; RowKey = 'abc'; Name = 'Reset'; ScheduledTime = $script:Future; TaskState = 'Completed'; Parameters = $script:AuthorParameters; CreatingPrincipalHash = $script:AuthorHash }
            }
            Mock -CommandName Add-CippQueueMessage -MockWith { $true }
        }

        It 're-stamps the live caller''s headers and creating principal' {
            Add-CIPPScheduledTask -RunNow -RowKey 'abc' -Headers ([pscustomobject]$script:Rerunner)

            $Stored = $script:CapturedEntity.Parameters | ConvertFrom-Json
            $Stored.Headers.'x-ms-client-principal-name' | Should -Be 'rerunner@contoso.com'
            $Stored.UserID | Should -Be 'victim@contoso.com'
            $script:CapturedEntity.CreatingPrincipalHash | Should -Be (Get-CIPPHeaderPrincipalHash -Headers $script:Rerunner)
        }

        It 'refuses a re-run that carries no caller identity' {
            Add-CIPPScheduledTask -RunNow -RowKey 'abc' | Should -BeLike 'Could not run task*caller identity*'
            Should -Invoke Add-CippQueueMessage -Times 0 -Exactly
        }
    }
}
