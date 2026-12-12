BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function Get-CIPPJITAdminApprovalRequirement { param($Roles, $TenantFilter) }
    function Get-CIPPJITAdminAllowedRoles { param($Headers) [pscustomobject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @(); CanAssignDirectoryRoles = $true } }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $AsApp) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/ConvertTo-CIPPODataFilterValue.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Authentication/Get-CIPPHeaderPrincipalHash.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Set-CIPPUserJITAdmin.ps1')

    $RequestId = '11111111-1111-1111-1111-111111111111'
    $Role = '62e90394-69f5-4237-9190-012177145e10'
    $Headers = @{ 'x-ms-client-principal' = 'e30=' }
    $Grant = @{ TenantFilter = 'contoso.com'; User = @{ UserPrincipalName = 'jit@contoso.com' }; Roles = @($Role); Action = 'AddRoles'; Headers = $Headers }
}

Describe 'Set-CIPPUserJITAdmin approval guard' {
    BeforeEach {
        Mock Get-CIPPJITAdminApprovalRequirement { [pscustomobject]@{ ApproverRoles = @('admin'); RequiredApprovals = 1 } }
        Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @(); CanAssignDirectoryRoles = $true } }
        Mock Get-CIPPAzDataTableEntity {
            [pscustomobject]@{ State = 'Completed'; Tenant = 'contoso.com'; TargetUser = 'jit@contoso.com'; RoleIds = "[`"$Role`"]"; GroupIds = '[]' }
        }
    }

    It 'blocks an elevation with no approved request' {
        { Set-CIPPUserJITAdmin @Grant -WhatIf } | Should -Throw '*no approved JIT Admin request*'
        Should -Invoke Get-CIPPJITAdminApprovalRequirement -ParameterFilter { $TenantFilter -eq 'contoso.com' }
    }

    It 'blocks an elevation that adds roles beyond the approved request' {
        $ExtraRole = '11111111-2222-3333-4444-555555555555'
        $Wider = $Grant.Clone(); $Wider.Roles = @($Role, $ExtraRole)
        { Set-CIPPUserJITAdmin @Wider -ApprovalRequestId $RequestId -WhatIf } | Should -Throw '*no approved JIT Admin request*'
    }

    It 'blocks an elevation that uses a non-GUID role id' {
        $Wider = $Grant.Clone(); $Wider.Roles = @($Role, 'other-role')
        { Set-CIPPUserJITAdmin @Wider -ApprovalRequestId $RequestId -WhatIf } | Should -Throw '*must be GUIDs*'
    }

    It 'blocks an elevation for a different user than the approved request' {
        $OtherUser = $Grant.Clone(); $OtherUser.User = @{ UserPrincipalName = 'other@contoso.com' }
        { Set-CIPPUserJITAdmin @OtherUser -ApprovalRequestId $RequestId -WhatIf } | Should -Throw '*no approved JIT Admin request*'
    }

    It 'allows an elevation covered by a provisioned request' {
        { Set-CIPPUserJITAdmin @Grant -ApprovalRequestId $RequestId -WhatIf } | Should -Not -Throw
    }

    It 'does not gate removals or elevations when no approval is required' {
        Mock Get-CIPPJITAdminApprovalRequirement { }
        { Set-CIPPUserJITAdmin @Grant -WhatIf } | Should -Not -Throw
        Mock Get-CIPPJITAdminApprovalRequirement { [pscustomobject]@{ ApproverRoles = @('admin'); RequiredApprovals = 1 } }
        $Removal = $Grant.Clone(); $Removal.Action = 'RemoveRoles'
        { Set-CIPPUserJITAdmin @Removal -WhatIf } | Should -Not -Throw
    }

    It 'blocks grant actions without caller identity headers' {
        $NoHeaders = @{ TenantFilter = 'contoso.com'; User = @{ UserPrincipalName = 'jit@contoso.com' }; Roles = @($Role); Action = 'AddRoles' }
        { Set-CIPPUserJITAdmin @NoHeaders -WhatIf } | Should -Throw '*caller identity headers*'
    }

    It 'blocks group elevation when the caller is template-restricted' {
        Mock Get-CIPPJITAdminAllowedRoles {
            [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role) }
        }
        Mock Get-CIPPJITAdminApprovalRequirement { }
        $Groups = $Grant.Clone()
        $Groups.Action = 'AddGroups'
        $Groups.Groups = @('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')
        $Groups.Roles = @()
        { Set-CIPPUserJITAdmin @Groups -WhatIf } | Should -Throw '*group membership elevation*'
    }

    Context 'destructive expiry actions' {
        BeforeEach {
            Mock Get-CIPPJITAdminApprovalRequirement { }
            $script:Destroy = @{ TenantFilter = 'contoso.com'; User = @{ UserPrincipalName = 'admin@contoso.com' }; Action = 'DeleteUser'; Headers = $Headers }
            $script:TargetId = '99999999-9999-9999-9999-999999999999'
            Mock New-GraphGetRequest { @() }
            Mock New-GraphGetRequest { [pscustomobject]@{ id = $script:TargetId } } -ParameterFilter { $uri -like '*/users/*?$select=id' }
        }

        It 'refuses <Action> without caller identity headers' -ForEach @(@{ Action = 'DeleteUser' }, @{ Action = 'DisableUser' }) {
            $NoHeaders = $script:Destroy.Clone(); $NoHeaders.Remove('Headers'); $NoHeaders.Action = $Action
            { Set-CIPPUserJITAdmin @NoHeaders -WhatIf } | Should -Throw '*caller identity headers*'
        }

        It 'refuses a caller without Identity.Role.ReadWrite' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $false; AllowedRoleIds = @(); CanAssignDirectoryRoles = $false } }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*Identity.Role.ReadWrite*'
        }

        It 'refuses a template-restricted caller when the target holds a role outside the template' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @('11111111-2222-3333-4444-555555555555'); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ roleTemplateId = $Role }) } -ParameterFilter { $uri -like '*transitiveMemberOf*' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*outside the caller''s JIT Role Template*'
        }

        It 'refuses a template-restricted caller when the target is PIM-<Kind> for a role outside the template' -ForEach @(
            @{ Kind = 'eligible'; Collection = 'roleEligibilityScheduleInstances' }
            @{ Kind = 'active'; Collection = 'roleAssignmentScheduleInstances' }
        ) {
            $GlobalAdmin = '62e90394-69f5-4237-9190-012177145e10'
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @('11111111-2222-3333-4444-555555555555'); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ roleDefinitionId = $GlobalAdmin }) } -ParameterFilter { $uri -like "*/$Collection*" }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*outside the caller''s JIT Role Template*'
            Should -Invoke New-GraphGetRequest -ParameterFilter { $uri -like "*/$Collection*principalId eq '$($script:TargetId)'*" }
        }

        It 'refuses a template-restricted caller when PIM assignments cannot be read' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { throw 'Graph unavailable' } -ParameterFilter { $uri -like '*roleEligibilityScheduleInstances*' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*could not be read*'
        }

        It 'refuses a template-restricted caller when the target object id cannot be resolved' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { [pscustomobject]@{ id = $null } } -ParameterFilter { $uri -like '*/users/*?$select=id' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*could not be read*'
        }

        It 'treats a tenant without a PIM licence as having no PIM assignments' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { throw 'The tenant needs to have Microsoft Entra ID P2 or Microsoft Entra ID Governance license.' } -ParameterFilter { $uri -like '*roleManagement/directory/*' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Not -Throw
        }

        It 'refuses a template-restricted caller when the target roles cannot be read' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { throw 'Graph unavailable' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Throw '*could not be read*'
        }

        It 'allows a template-restricted caller to remove an account holding only template roles' {
            Mock Get-CIPPJITAdminAllowedRoles { [pscustomobject]@{ Resolved = $true; Restricted = $true; AllowedRoleIds = @($Role); CanAssignDirectoryRoles = $true } }
            Mock New-GraphGetRequest { @([pscustomobject]@{ roleTemplateId = $Role }) } -ParameterFilter { $uri -like '*transitiveMemberOf*' }
            Mock New-GraphGetRequest { @([pscustomobject]@{ roleDefinitionId = $Role }) } -ParameterFilter { $uri -like '*roleEligibilityScheduleInstances*' }
            { Set-CIPPUserJITAdmin @script:Destroy -WhatIf } | Should -Not -Throw
        }

        It 'refuses a target UPN carrying a path or fragment character' {
            $Fragment = $script:Destroy.Clone(); $Fragment.User = @{ UserPrincipalName = 'jit@contoso.com#/../victim@contoso.com' }
            { Set-CIPPUserJITAdmin @Fragment -WhatIf } | Should -Throw '*plain user principal name*'
        }
    }

    Context 'running inside a scheduled task' {
        BeforeEach {
            $script:CippScheduledTaskIdStorage = [System.Threading.AsyncLocal[string]]::new()
            $script:CippScheduledTaskIdStorage.Value = "task-1'"
        }
        AfterEach {
            $script:CippScheduledTaskIdStorage = $null
        }

        It 'refuses replayed headers when the task has no creating principal' {
            Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = "task-1'" } } -ParameterFilter { $Filter -like "*PartitionKey eq 'ScheduledTask'*" }
            { Set-CIPPUserJITAdmin @Grant -ApprovalRequestId $RequestId -WhatIf } | Should -Throw '*no verified creating principal*'
            Should -Invoke Get-CIPPAzDataTableEntity -ParameterFilter { $Filter -like "*RowKey eq 'task-1'''*" }
        }

        It 'refuses replayed headers that differ from the creating principal' {
            $OtherHash = Get-CIPPHeaderPrincipalHash -Headers @{ 'x-ms-client-principal' = 'other' }
            Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CreatingPrincipalHash = $OtherHash } } -ParameterFilter { $Filter -like "*PartitionKey eq 'ScheduledTask'*" }
            { Set-CIPPUserJITAdmin @Grant -ApprovalRequestId $RequestId -WhatIf } | Should -Throw '*no verified creating principal*'
        }

        It 'trusts replayed headers that match the creating principal' {
            $Hash = Get-CIPPHeaderPrincipalHash -Headers $Headers
            Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ CreatingPrincipalHash = $Hash } } -ParameterFilter { $Filter -like "*PartitionKey eq 'ScheduledTask'*" }
            { Set-CIPPUserJITAdmin @Grant -ApprovalRequestId $RequestId -WhatIf } | Should -Not -Throw
        }
    }
}
