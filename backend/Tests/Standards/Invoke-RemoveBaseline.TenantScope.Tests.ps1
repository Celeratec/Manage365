# Deleting a baseline must respect the caller's tenant scope. A scoped caller may only remove
# baselines whose assigned tenants are all in their list; an unassigned or AllTenants baseline
# needs AllTenants scope. Nothing may be removed when the check refuses.

BeforeAll {
    $BackendRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $FunctionPath = Join-Path $BackendRoot 'Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Tenant/Standards/Invoke-RemoveBaseline.ps1'

    ([PSObject].Assembly.GetType('System.Management.Automation.TypeAccelerators')).GetMethod('Add').Invoke(
        $null, @('HttpStatusCode', [System.Net.HttpStatusCode]))

    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }

    function Test-CIPPAccess { param($Request, [switch]$TenantList) }
    function Get-CippTable { param($tablename) }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter, $Property, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function Expand-CIPPTenantGroups { param($TenantFilter) }
    function Get-Tenants { param($TenantFilter) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }

    . $FunctionPath

    function New-Request {
        param([string]$Id = 'baseline-1')
        [pscustomobject]@{
            Params  = @{ CIPPEndpoint = 'RemoveBaseline' }
            Headers = @{ 'x-ms-client-principal' = 'e30=' }
            Body    = [pscustomobject]@{ ID = $Id }
            Query   = [pscustomobject]@{}
        }
    }

    function New-Rollout {
        param($AssignedTo)
        [pscustomobject]@{
            PartitionKey = 'rollout'
            RowKey       = 'baseline-1'
            templateName = 'Test baseline'
            assignedTo   = $AssignedTo
        }
    }
}

Describe 'Invoke-RemoveBaseline tenant scope' {
    BeforeEach {
        $script:Removed = $false
        Mock -CommandName Get-CippTable -MockWith { @{ Context = 'stub' } }
        Mock -CommandName Remove-CIPPAzDataTableEntity -MockWith { $script:Removed = $true }
        Mock -CommandName Write-LogMessage -MockWith { }
        Mock -CommandName Expand-CIPPTenantGroups -MockWith { @() }
        Mock -CommandName Get-Tenants -MockWith { [pscustomobject]@{ customerId = 'unknown' } }
        Mock -CommandName Get-CIPPAzDataTableEntity -MockWith {
            if ($Filter -like "PartitionKey eq 'rollout'*") { return (New-Rollout -AssignedTo $script:AssignedTo) }
            return $null
        }
    }

    It 'refuses a scoped caller when an assigned tenant is outside their list' {
        $script:AssignedTo = '[{"value":"tid-other","label":"Other","type":"Tenant","addedFields":{"customerId":"tid-other"}}]'
        Mock -CommandName Test-CIPPAccess -MockWith { @('tid-allowed') }

        $Response = Invoke-RemoveBaseline -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::Forbidden)
        $script:Removed | Should -BeFalse
    }

    It 'allows a scoped caller when every assigned tenant is inside their list' {
        $script:AssignedTo = '[{"value":"tid-allowed","label":"Allowed","type":"Tenant","addedFields":{"customerId":"tid-allowed"}}]'
        Mock -CommandName Test-CIPPAccess -MockWith { @('tid-allowed') }

        $Response = Invoke-RemoveBaseline -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $script:Removed | Should -BeTrue
    }

    It 'refuses a scoped caller for an unassigned baseline' {
        $script:AssignedTo = '[]'
        Mock -CommandName Test-CIPPAccess -MockWith { @('tid-allowed') }

        $Response = Invoke-RemoveBaseline -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::Forbidden)
        $script:Removed | Should -BeFalse
    }

    It 'refuses a scoped caller for an AllTenants baseline' {
        $script:AssignedTo = '[{"value":"AllTenants","label":"All Tenants","type":"Tenant"}]'
        Mock -CommandName Test-CIPPAccess -MockWith { @('tid-allowed') }

        $Response = Invoke-RemoveBaseline -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::Forbidden)
        $script:Removed | Should -BeFalse
    }

    It 'lets an AllTenants caller remove an unassigned or AllTenants baseline' {
        $script:AssignedTo = '[{"value":"AllTenants","label":"All Tenants","type":"Tenant"}]'
        Mock -CommandName Test-CIPPAccess -MockWith { @('AllTenants') }

        $Response = Invoke-RemoveBaseline -Request (New-Request) -TriggerMetadata $null

        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $script:Removed | Should -BeTrue
    }
}
