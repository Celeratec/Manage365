# A synced baseline saved with no GitHub block is a local edit not yet pushed - flag it true.
# A save with a GitHub block that pushes successfully clears the flag (via Push-CIPPBaselineToRepo's
# own rollout stamp); a failed push must leave it true, so AddBaseline never writes false itself.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-AddBaseline.ps1'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Get-CIPPTable { param($TableName) @{ Context = "stub-$TableName" } }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/GitHub/Test-CIPPRepoSource.ps1')
    function ConvertTo-CIPPODataFilterValue { param($Value, $Type) "$Value" }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Write-LogMessage { param($headers, $API, $message, $Sev, $LogData) }
    # Untyped (unlike the real [bool] param) so $LocalChanges is $null when the caller
    # didn't pass -LocalChanges at all, distinguishing "not passed" from "passed $false".
    function New-CIPPBaseline { param($Baseline, $User, $Source, $SHA, $SourcePath, $LocalChanges) }
    function Push-CIPPBaselineToRepo { param($GUID, $FullName, $Message) }
    function Get-CIPPBaselineAssignmentTargets { param($GUID) }
    function Assert-CippTenantAccess { param($Request, $TenantFilter) }
    . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Get-CippErrorStatusCode.ps1')

    . $FunctionPath

    function New-Request {
        param($Guid, $GitHub, $AssignedTenants)
        $Principal = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tester@example.com"}'))
        $BodyProps = [ordered]@{
            GUID         = $Guid
            templateName = 'My Baseline'
            stages       = @([pscustomobject]@{ name = 'Stage 1'; standards = @() })
        }
        if ($GitHub) { $BodyProps['GitHub'] = $GitHub }
        if ($AssignedTenants) { $BodyProps['assignedTenants'] = $AssignedTenants }
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'AddBaseline' }
            Headers = @{ 'x-ms-client-principal' = $Principal }
            Body    = [pscustomobject]$BodyProps
        }
    }
}

Describe 'Invoke-AddBaseline LocalChanges' {
    BeforeEach {
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName New-CIPPBaseline -MockWith { @{ GUID = 'baseline-1'; DeltaCount = 0 } }
    }

    It 'passes -LocalChanges:$true on a plain save of a synced baseline (no GitHub block)' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ RowKey = 'baseline-1'; Source = 'Org/repo'; SHA = 'abc123' }
        }
        $null = Invoke-AddBaseline -Request (New-Request -Guid 'baseline-1')
        Should -Invoke New-CIPPBaseline -Times 1 -ParameterFilter { $LocalChanges -eq $true }
    }

    It 'does not pass -LocalChanges for a baseline that was never synced' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        $null = Invoke-AddBaseline -Request (New-Request -Guid 'baseline-2')
        Should -Invoke New-CIPPBaseline -Times 1 -ParameterFilter { $null -eq $LocalChanges }
    }

    It 'does not pass -LocalChanges when a GitHub block is sent, and pushes after the save' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ RowKey = 'baseline-1'; Source = 'Org/repo'; SHA = 'abc123' }
        }
        Mock -CommandName Push-CIPPBaselineToRepo -MockWith { @{ resultText = 'ok'; state = 'success' } }

        $Response = Invoke-AddBaseline -Request (New-Request -Guid 'baseline-1' -GitHub ([pscustomobject]@{ FullName = 'Org/repo'; Message = 'push it' }))

        Should -Invoke New-CIPPBaseline -Times 1 -ParameterFilter { $null -eq $LocalChanges }
        Should -Invoke Push-CIPPBaselineToRepo -Times 1 -ParameterFilter { $GUID -eq 'baseline-1' -and $FullName -eq 'Org/repo' }
        $Response.Body.Results | Should -BeLike '*Pushed to Org/repo*'
    }

    It 'leaves the flag alone (no explicit write) when the push fails' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            [pscustomobject]@{ RowKey = 'baseline-1'; Source = 'Org/repo'; SHA = 'abc123' }
        }
        Mock -CommandName Push-CIPPBaselineToRepo -MockWith { @{ resultText = 'boom'; state = 'error' } }

        $Response = Invoke-AddBaseline -Request (New-Request -Guid 'baseline-1' -GitHub ([pscustomobject]@{ FullName = 'Org/repo'; Message = 'push it' }))

        Should -Invoke New-CIPPBaseline -Times 1 -ParameterFilter { $null -eq $LocalChanges }
        $Response.Body.Results | Should -BeLike '*Failed to push*'
    }
}

Describe 'Invoke-AddBaseline assignment authorization' {
    BeforeEach {
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName New-CIPPBaseline -MockWith { @{ GUID = 'baseline-1'; DeltaCount = 0 } }
        Mock -CommandName Assert-CippTenantAccess -MockWith { }
        Mock -CommandName Get-CIPPBaselineAssignmentTargets -MockWith { @() }
    }

    It 'authorizes the assigned tenants of a new baseline' {
        $Assigned = @([pscustomobject]@{ value = 'tenant-1.onmicrosoft.com'; label = 'T1'; type = 'Tenant' }, [pscustomobject]@{ value = 'AllTenants'; label = 'All'; type = 'Tenant' })
        $null = Invoke-AddBaseline -Request (New-Request -AssignedTenants $Assigned)
        Should -Invoke Assert-CippTenantAccess -Times 1 -Exactly -ParameterFilter {
            @($TenantFilter).Count -eq 2 -and @($TenantFilter.value) -contains 'tenant-1.onmicrosoft.com' -and @($TenantFilter.value) -contains 'AllTenants'
        }
        Should -Invoke Get-CIPPBaselineAssignmentTargets -Times 0
    }

    It 'also authorizes what an existing baseline already runs against when it is re-saved' {
        Mock -CommandName Get-CIPPBaselineAssignmentTargets -MockWith { @('AllTenants') }
        $Assigned = @([pscustomobject]@{ value = 'tenant-1.onmicrosoft.com'; label = 'T1'; type = 'Tenant' })
        $null = Invoke-AddBaseline -Request (New-Request -Guid 'baseline-1' -AssignedTenants $Assigned)
        Should -Invoke Get-CIPPBaselineAssignmentTargets -Times 1 -Exactly -ParameterFilter { $GUID -eq 'baseline-1' }
        Should -Invoke Assert-CippTenantAccess -Times 1 -Exactly -ParameterFilter { @($TenantFilter) -contains 'AllTenants' -and @($TenantFilter.value) -contains 'tenant-1.onmicrosoft.com' }
    }

    It 'returns 403 and saves nothing when a target is out of scope' {
        Mock -CommandName Assert-CippTenantAccess -MockWith { throw [System.UnauthorizedAccessException]::new("Your roles don't include tenant-2.") }
        $Assigned = @([pscustomobject]@{ value = 'tenant-2.onmicrosoft.com'; label = 'T2'; type = 'Tenant' })
        $Response = Invoke-AddBaseline -Request (New-Request -AssignedTenants $Assigned)
        $Response.StatusCode | Should -Be 403
        Should -Invoke New-CIPPBaseline -Times 0
    }
}

Describe 'Invoke-ExecBaselineAddStandard assignment authorization' {
    BeforeAll {
        . (Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-ExecBaselineAddStandard.ps1')
        function Get-CIPPBaselineDefinition { param($Name) }
        function Get-CIPPBaseline { param($ID) }
    }
    BeforeEach {
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName New-CIPPBaseline -MockWith { @{ GUID = 'baseline-1'; DeltaCount = 1 } }
        Mock -CommandName Get-CIPPBaselineDefinition -MockWith { [pscustomobject]@{ label = 'Std'; multiple = $false } }
        Mock -CommandName Get-CIPPBaseline -MockWith {
            [pscustomobject]@{ GUID = 'baseline-1'; templateName = 'B'; assignments = @(); exclusions = @(); stages = @([pscustomobject]@{ name = 'S1'; logic = 'and'; conditions = @(); standardsConfig = @() }) }
        }
        Mock -CommandName Get-CIPPBaselineAssignmentTargets -MockWith { @('AllTenants') }
        $script:AddStandardRequest = [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'ExecBaselineAddStandard' }
            Headers = @{ 'x-ms-client-principal' = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"userDetails":"tester@example.com"}')) }
            Body    = [pscustomobject]@{ baselineId = 'baseline-1'; standard = 'Std'; remediateEnabled = $true }
        }
    }

    It 'refuses to add a standard to a baseline assigned beyond the caller scope' {
        Mock -CommandName Assert-CippTenantAccess -MockWith { throw [System.UnauthorizedAccessException]::new("Your roles don't allow this on all tenants at once.") }
        $Response = Invoke-ExecBaselineAddStandard -Request $script:AddStandardRequest
        $Response.StatusCode | Should -Be 403
        Should -Invoke Assert-CippTenantAccess -Times 1 -Exactly -ParameterFilter { @($TenantFilter) -contains 'AllTenants' }
        Should -Invoke New-CIPPBaseline -Times 0
    }

    It 'saves when the caller covers every assigned tenant' {
        Mock -CommandName Assert-CippTenantAccess -MockWith { }
        $Response = Invoke-ExecBaselineAddStandard -Request $script:AddStandardRequest
        $Response.StatusCode | Should -Be 200
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly
    }
}

Describe 'Get-CIPPBaselineAssignmentTargets' {
    BeforeAll {
        . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Baselines/Get-CIPPBaselineAssignmentTargets.ps1')
    }

    It 'returns the runnable scopes of the delta rows once each, skipping the import placeholder' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            @(
                [pscustomobject]@{ scope = 'tenant'; scopeId = 'tenant-1.onmicrosoft.com'; scopeName = 'tenant-1.onmicrosoft.com' }
                [pscustomobject]@{ scope = 'tenant'; scopeId = 'tenant-1.onmicrosoft.com'; scopeName = 'tenant-1.onmicrosoft.com' }
                [pscustomobject]@{ scope = 'group'; scopeId = 'group-1'; scopeName = 'Group One' }
                [pscustomobject]@{ scope = 'allTenants'; scopeId = 'AllTenants'; scopeName = 'AllTenants' }
                [pscustomobject]@{ scope = 'tenant'; scopeId = 'Exported Template'; scopeName = 'Exported Template' }
            )
        }
        $Targets = @(Get-CIPPBaselineAssignmentTargets -GUID 'baseline-1')
        $Targets.Count | Should -Be 3
        $Targets | Should -Contain 'tenant-1.onmicrosoft.com'
        $Targets | Should -Contain 'AllTenants'
        ($Targets | Where-Object { $_.type -eq 'Group' }).value | Should -Be 'group-1'
    }
}

Describe 'Import-CIPPBaselineTemplate assignment' {
    BeforeAll {
        . (Join-Path $BackendRoot 'Modules/CIPPCore/Public/Baselines/Import-CIPPBaselineTemplate.ps1')
    }

    It 'lands on the Exported Template placeholder whatever the repository file assigns' {
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith { $null }
        Mock -CommandName New-CIPPBaseline -MockWith { @{ GUID = 'baseline-9'; DeltaCount = 1 } }
        $File = [pscustomobject]@{
            templateName    = 'Repo baseline'
            assignedTenants = @([pscustomobject]@{ value = 'AllTenants'; label = 'All'; type = 'Tenant' })
            stages          = @([pscustomobject]@{ name = 'S1'; standards = @('Std') })
        }
        $null = Import-CIPPBaselineTemplate -Baseline $File -FullName 'Org/repo' -Branch 'main' -SHA 'abc' -Path 'baselines/x.json' -User 'tester'
        Should -Invoke New-CIPPBaseline -Times 1 -Exactly -ParameterFilter {
            @($Baseline.assignedTenants).Count -eq 1 -and @($Baseline.assignedTenants)[0].value -eq 'Exported Template'
        }
    }
}
