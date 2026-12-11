function Invoke-ExecRoleAssignment {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Identity.Role.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $TenantFilter = $Request.Body.tenantFilter
    $UserId = $Request.Body.userId
    $UserPrincipalName = $Request.Body.userPrincipalName
    $DisplayName = $Request.Body.displayName
    $Reason = $Request.Body.reason ?? 'No reason provided'
    # userId is pasted into Graph paths; reject anything that is not a GUID.
    $ParsedUserId = [guid]::Empty
    if (-not [guid]::TryParse([string]$UserId, [ref]$ParsedUserId)) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ 'Results' = @('userId must be a GUID.') }
        }
    }
    $UserId = $ParsedUserId.ToString('D')

    # Normalize action to a single string. An array such as ["Add","Noop"] makes `-in` false
    # while `switch` still dispatches Add, which would skip the JIT gate below.
    $ActionRaw = $Request.Body.action
    if ($ActionRaw -is [System.Collections.IEnumerable] -and $ActionRaw -isnot [string]) {
        $ActionValues = @($ActionRaw | ForEach-Object { if ($null -ne $_.value) { "$($_.value)" } else { "$_" } } | Where-Object { $_ })
        if ($ActionValues.Count -ne 1) {
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ 'Results' = @('action must be a single value: Add, Remove, or AddTemporary.') }
            }
        }
        $Action = $ActionValues[0]
    } else {
        $Action = if ($null -ne $ActionRaw.value) { "$($ActionRaw.value)" } else { "$ActionRaw" }
    }
    if ($Action -notin @('Add', 'Remove', 'AddTemporary')) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ 'Results' = @("Unknown action '$Action'. Use Add, Remove, or AddTemporary.") }
        }
    }

    $Roles = if ($Request.Body.roles.value) {
        $Request.Body.roles | ForEach-Object { $_.value }
    } else {
        @($Request.Body.roles)
    }
    # Role template ids are pasted into Graph OData URLs. Reject anything that is not a GUID so
    # path-injection cannot retarget the call past the allow-list comparison.
    $InvalidRoles = [System.Collections.Generic.List[string]]::new()
    foreach ($RoleCandidate in @($Roles)) {
        if (-not $RoleCandidate) { continue }
        $ParsedRoleId = [guid]::Empty
        if (-not [guid]::TryParse([string]$RoleCandidate, [ref]$ParsedRoleId)) {
            $InvalidRoles.Add([string]$RoleCandidate)
        }
    }
    if ($InvalidRoles.Count -gt 0) {
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ 'Results' = @("Role id(s) must be GUIDs: $($InvalidRoles -join ', ')") }
        }
    }

    # Normalize role ids to canonical GUID strings for Graph URLs and comparisons.
    $Roles = @($Roles | ForEach-Object { if ($_) { ([guid]$_).ToString('D') } })

    # Apply the same JIT Role Template allow-list and approval gate that ExecJITAdmin uses, so
    # this direct assignment path cannot grant privileged roles the JIT policy would refuse.
    if ($Action -in @('Add', 'AddTemporary') -and @($Roles).Count -gt 0) {
        # An API client's role lives in the ApiClients table, not in x-ms-client-principal, so the
        # helper resolves both shapes. When the caller cannot be resolved, refuse rather than treat as unrestricted.
        $AllowedRoles = Get-CIPPJITAdminAllowedRoles -Headers $Headers
        if ($AllowedRoles.PSObject.Properties.Name -contains 'Resolved' -and -not $AllowedRoles.Resolved) {
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Forbidden
                Body       = @{ 'Results' = @('The roles of the calling principal could not be determined, so this role assignment cannot be authorized.') }
            }
        }
        if ($AllowedRoles.Restricted) {
            $ForbiddenRoles = @($Roles | Where-Object { $_ -and $AllowedRoles.AllowedRoleIds -notcontains $_ })
            if ($ForbiddenRoles.Count -gt 0) {
                return [HttpResponseContext]@{
                    StatusCode = [HttpStatusCode]::Forbidden
                    Body       = @{ 'Results' = @("You are not permitted to assign the following role(s): $($ForbiddenRoles -join ', ')") }
                }
            }
        }
        if (Get-CIPPJITAdminApprovalRequirement -Roles $Roles -TenantFilter $TenantFilter) {
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::Forbidden
                Body       = @{ 'Results' = @('This role assignment requires approval. Raise a JIT Admin request so it can be approved.') }
            }
        }
    }

    $Results = [System.Collections.Generic.List[object]]::new()

    try {
        $UserObj = New-GraphGetRequest -Uri "https://graph.microsoft.com/beta/users/$UserId" -tenantid $TenantFilter

        switch ($Action) {
            'Add' {
                foreach ($Role in $Roles) {
                    try {
                        $Body = @{
                            '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                        } | ConvertTo-Json -Compress
                        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$Role')/members/`$ref" -tenantid $TenantFilter -body $Body
                    } catch {
                        $RoleError = Get-NormalizedError -Message $_.Exception.Message
                        if ($RoleError -notmatch 'already exist') {
                            throw $RoleError
                        }
                    }
                }
                # Audit text from the ids sent to Graph and the account Graph resolved — not labels.
                $RoleNames = ($Roles -join ', ')
                $AuditTarget = "$($UserObj.displayName) ($($UserObj.userPrincipalName))"
                $Message = "Successfully assigned roles ($RoleNames) to $AuditTarget"
                $Results.Add($Message)
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
            }
            'Remove' {
                foreach ($Role in $Roles) {
                    try {
                        $null = New-GraphPOSTRequest -type DELETE -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$Role')/members/$($UserObj.id)/`$ref" -tenantid $TenantFilter
                    } catch {
                        $RoleError = Get-NormalizedError -Message $_.Exception.Message
                        throw $RoleError
                    }
                }
                $RoleNames = ($Roles -join ', ')
                $AuditTarget = "$($UserObj.displayName) ($($UserObj.userPrincipalName))"
                $Message = "Successfully removed roles ($RoleNames) from $AuditTarget"
                $Results.Add($Message)
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
            }
            'AddTemporary' {
                foreach ($Role in $Roles) {
                    try {
                        $Body = @{
                            '@odata.id' = "https://graph.microsoft.com/v1.0/directoryObjects/$($UserObj.id)"
                        } | ConvertTo-Json -Compress
                        $null = New-GraphPOSTRequest -uri "https://graph.microsoft.com/beta/directoryRoles(roleTemplateId='$Role')/members/`$ref" -tenantid $TenantFilter -body $Body
                    } catch {
                        $RoleError = Get-NormalizedError -Message $_.Exception.Message
                        if ($RoleError -notmatch 'already exist') {
                            throw $RoleError
                        }
                    }
                }

                $Expiration = ([System.DateTimeOffset]::FromUnixTimeSeconds($Request.Body.expiration)).DateTime

                $RemoveTaskBody = [pscustomobject]@{
                    TenantFilter  = $TenantFilter
                    Name          = "Role Assignment (Remove): $($UserObj.userPrincipalName)"
                    Command       = @{
                        value = 'Invoke-ExecRoleAssignment'
                        label = 'Invoke-ExecRoleAssignment'
                    }
                    Parameters    = [pscustomobject]@{
                        Body = @{
                            tenantFilter      = $TenantFilter
                            userId            = $UserObj.id
                            userPrincipalName = $UserObj.userPrincipalName
                            displayName       = $UserObj.displayName
                            roles             = @($Roles)
                            action            = 'Remove'
                            reason            = "Scheduled removal - $Reason"
                        }
                    }
                    ScheduledTime = $Request.Body.expiration
                    PostExecution = @{
                        Webhook = $false
                        Email   = $false
                        PSA     = $false
                    }
                }
                $null = Add-CIPPScheduledTask -Task $RemoveTaskBody -hidden $false

                $RoleNames = ($Roles -join ', ')
                $AuditTarget = "$($UserObj.displayName) ($($UserObj.userPrincipalName))"
                $Message = "Successfully assigned temporary roles ($RoleNames) to $AuditTarget. Roles will be removed on $($Expiration.ToString('g')). Reason: $Reason"
                $Results.Add($Message)
                Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message $Message -Sev 'Info'
            }
        }

        $StatusCode = [HttpStatusCode]::OK
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Results.Add("Failed to $Action role assignment. $($ErrorMessage.NormalizedError)")
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantFilter -message "Failed to $Action role assignment for $UserPrincipalName. $($ErrorMessage.NormalizedError)" -Sev 'Error'
        $StatusCode = [HttpStatusCode]::BadRequest
    }

    return [HttpResponseContext]@{
        StatusCode = $StatusCode
        Body       = @{ Results = @($Results) }
    }
}
