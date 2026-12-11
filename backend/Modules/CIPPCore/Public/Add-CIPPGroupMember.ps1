function Add-CIPPGroupMember {
    <#
    .SYNOPSIS
    Adds one or more members to a specified group.

    .DESCRIPTION
    Adds directory objects (users, groups, etc.) to a group. Routes through Exchange for
    distribution lists and mail-enabled security groups, Graph for everything else.
    Resolves identities via Resolve-CIPPDirectoryId so callers can pass ids or UPNs/mail.

    .PARAMETER Headers
    The headers to include in the request, typically containing authentication tokens. This is supplied automatically by the API

    .PARAMETER GroupType
    Optional fallback type when Graph/Exchange cannot classify the target group.

    .PARAMETER GroupId
    The unique identifier of the group to which the member will be added.

    .PARAMETER Member
    An array of member identifiers (object ids, UPNs, or mail addresses).

    .PARAMETER TenantFilter
    The tenant identifier to filter the request.

    .PARAMETER APIName
    The name of the API operation being performed. Defaults to 'Add Group Member'.
    #>
    [CmdletBinding()]
    param(
        $Headers,
        [string]$GroupType,
        [string]$GroupId,
        [string[]]$Member,
        [string]$TenantFilter,
        [string]$APIName = 'Add Group Member'
    )
    try {
        $ODataBindString = 'https://graph.microsoft.com/v1.0/directoryObjects/{0}'
        $Group = Get-CIPPGroupType -GroupId $GroupId -TenantFilter $TenantFilter -FallbackGroupType $GroupType
        $GroupName = $Group.DisplayName

        # Role-assignable groups and CIPP AccessRoleGroups mappings grant elevated access via
        # membership. Refuse the add for template-restricted callers, and fail closed when identity
        # headers are missing (scheduled tasks) or the group's role-assignable flag cannot be read.
        if ($GroupId) {
            # Reject path-injection characters that retarget Graph URLs; canonicalize GUIDs when present.
            if ("$GroupId" -match '[/?#\\]|(\.\.)') {
                $Message = "Blocked adding members to group '$GroupName': group id contains illegal path characters."
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                throw $Message
            }
            $ParsedGroupId = [guid]::Empty
            if ([guid]::TryParse([string]$GroupId, [ref]$ParsedGroupId)) {
                $GroupId = $ParsedGroupId.ToString('D')
            }

            $RoleAssignable = $false
            try {
                $GroupMeta = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/groups/$GroupId`?`$select=id,isAssignableToRole" -tenantid $TenantFilter
                $RoleAssignable = [bool]$GroupMeta.isAssignableToRole
            } catch {
                Write-Warning "Add-CIPPGroupMember: could not read isAssignableToRole for '$GroupId': $($_.Exception.Message)"
                $RoleAssignable = $true
            }

            $IsAccessRoleGroup = $false
            try {
                $AccessGroupsTable = Get-CippTable -TableName AccessRoleGroups
                $AccessGroups = @(Get-CIPPAzDataTableEntity @AccessGroupsTable -Filter "PartitionKey eq 'AccessRoleGroups'")
                $IsAccessRoleGroup = @($AccessGroups | Where-Object { $_.GroupId -eq $GroupId }).Count -gt 0
            } catch {
                # AccessRoleGroups is partner-tenant CIPP config; a read failure must not block every
                # customer-tenant membership write. Role-assignable still fails closed below.
                Write-Warning "Add-CIPPGroupMember: could not read AccessRoleGroups for '$GroupId': $($_.Exception.Message)"
            }

            if ($RoleAssignable -or $IsAccessRoleGroup) {
                $MustRefuse = $true
                if ($Headers) {
                    $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
                    $MustRefuse = (($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) -or $AllowedRoles.Restricted)
                }
                if ($MustRefuse) {
                    $Message = "Blocked adding members to privileged group '$GroupName': caller is restricted by a JIT Role Template or could not be identified."
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                    throw $Message
                }
                if (Get-CIPPJITAdminApprovalRequirement -Roles @() -TenantFilter $TenantFilter -GroupOrTapElevation) {
                    $Message = "Blocked adding members to privileged group '$GroupName': this membership change requires an approved JIT Admin request."
                    Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Alert'
                    throw $Message
                }
            }
        }

        $ResolvedMembers = @(Resolve-CIPPDirectoryId -Identity $Member -TenantFilter $TenantFilter)

        $SuccessfulMembers = [System.Collections.Generic.List[string]]::new()
        $FailedMembers = [System.Collections.Generic.List[string]]::new()

        foreach ($Entry in $ResolvedMembers) {
            if (-not $Entry.Resolved -or -not $Entry.Id) {
                $FailedMembers.Add("$($Entry.Label) (directory object not found)")
            }
        }
        $ValidMembers = @($ResolvedMembers | Where-Object { $_.Resolved -and $_.Id })

        if ($Group.IsExchangeBacked) {
            $ExoBulkRequests = [System.Collections.Generic.List[object]]::new()
            $ExoLogs = [System.Collections.Generic.List[object]]::new()

            foreach ($Entry in $ValidMembers) {
                $OperationGuid = [Guid]::NewGuid().ToString()
                $ExoMember = $Entry.ExchangeIdentity ?? $Entry.Id
                $Params = @{ Identity = $GroupId; Member = $ExoMember; BypassSecurityGroupManagerCheck = $true }
                $ExoBulkRequests.Add(@{
                        CmdletInput   = @{
                            CmdletName = 'Add-DistributionGroupMember'
                            Parameters = $Params
                        }
                        OperationGuid = $OperationGuid
                    })
                $ExoLogs.Add(@{
                        message       = "Added member $($Entry.Label) to group $($GroupName)"
                        target        = $ExoMember
                        OperationGuid = $OperationGuid
                    })
            }

            if ($ExoBulkRequests.Count -gt 0) {
                $RawExoRequest = New-ExoBulkRequest -tenantid $TenantFilter -cmdletArray @($ExoBulkRequests)
                $ExoResults = Resolve-CippExoBulkResult -Response $RawExoRequest -Operations $ExoLogs

                foreach ($ExoResult in $ExoResults) {
                    $Entry = $ValidMembers | Where-Object {
                        ($_.ExchangeIdentity ?? $_.Id) -eq $ExoResult.Operation.target
                    } | Select-Object -First 1
                    $Label = $Entry.Label ?? $ExoResult.Operation.target
                    $AlreadyMember = $ExoResult.ErrorMessage -match 'already (a )?member|already exist'
                    if ($ExoResult.Success -or $AlreadyMember) {
                        $ExoMessage = if ($AlreadyMember) { "Member $Label is already in group $($GroupName)" } else { $ExoResult.Operation.message }
                        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $ExoMessage -Sev 'Info'
                        $SuccessfulMembers.Add($Label)
                    } else {
                        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Failed to add member $Label to group $($GroupName): $($ExoResult.ErrorMessage)" -Sev 'Error'
                        $FailedMembers.Add("$Label ($($ExoResult.ErrorMessage))")
                    }
                }
            }
        } else {
            $AddRequests = foreach ($Entry in $ValidMembers) {
                @{
                    id      = $Entry.Id
                    method  = 'POST'
                    url     = "/groups/$($GroupId)/members/`$ref"
                    body    = @{ '@odata.id' = ($ODataBindString -f $Entry.Id) }
                    headers = @{ 'Content-Type' = 'application/json' }
                }
            }
            if (@($AddRequests).Count -gt 0) {
                $AddResults = New-GraphBulkRequest -tenantid $TenantFilter -Requests @($AddRequests)
                foreach ($Result in $AddResults) {
                    $Entry = $ValidMembers | Where-Object { $_.Id -eq $Result.id } | Select-Object -First 1
                    $Label = $Entry.Label ?? $Result.id
                    $GraphError = $Result.body.error.message
                    $AlreadyMember = $GraphError -match 'already exist'
                    if (($Result.status -ge 200 -and $Result.status -le 299) -or $AlreadyMember) {
                        if ($AlreadyMember) {
                            Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Member $Label is already in group $($GroupName)" -Sev 'Info'
                        }
                        $SuccessfulMembers.Add($Label)
                    } else {
                        $ErrorText = Get-NormalizedError -message ($GraphError ?? "Request failed with status $($Result.status)") | Select-Object -First 1
                        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Failed to add member $Label to group $($GroupName): $ErrorText" -Sev 'Error'
                        $FailedMembers.Add("$Label ($ErrorText)")
                    }
                }
            }
        }
        $Messages = [System.Collections.Generic.List[string]]::new()
        if ($SuccessfulMembers.Count -gt 0) {
            $Messages.Add("Successfully added $($SuccessfulMembers -join ', ') to group $($GroupName).")
        }
        if ($FailedMembers.Count -gt 0) {
            $Messages.Add("Failed to add $($FailedMembers -join '; ').")
        }
        $Results = $Messages -join ' '
        if ($SuccessfulMembers.Count -eq 0 -and $FailedMembers.Count -gt 0) {
            throw $Results
        }
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -Sev 'Info'
        return $Results
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $MemberList = if ($ResolvedMembers) {
            ($ResolvedMembers | ForEach-Object { $_.Label ?? $_.Input }) -join ', '
        } else {
            ($Member -join ', ')
        }
        $Results = "Failed to add $MemberList to group $($GroupName ?? $GroupId) - $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Results -Sev 'error' -LogData $ErrorMessage
        throw $Results
    }
}
