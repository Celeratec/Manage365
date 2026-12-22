function Invoke-ExecTenantCPVRefresh {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        Tenant.CPV.ReadWrite
    .DESCRIPTION
        Guarded single-tenant CPV permissions refresh. dryRun/preview defaults to true. Never
        resets the service principal (ResetSP / reset / Partner Center applicationconsents DELETE
        are refused). Requires tenantFilter, ticketNumber (6 to 8 digits), and reason. Refuses
        AllTenants, tenant groups, PartnerTenant, the partner tenant id, unknown tenants, and
        directTenant privilege. Execute applies Set-CIPPCPVConsent -ResetSP false only when the
        CIPP-SAM principal is missing, then CIPPDefaults app/delegated permissions and SAM admin
        roles. A durable 10-minute per-tenant cooldown applies to execute.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Gate = Test-CIPPGuardedWriteRequest -Request $Request -IsWrite -DefaultDryRun
    if (-not $Gate.Ok) {
        $Headers = @{}
        if ($Gate.StatusCode -eq 429) { $Headers['Retry-After'] = [string]$Gate.RetryAfter }
        return [HttpResponseContext]@{ StatusCode = $Gate.StatusCode; Headers = $Headers; Body = @{ Results = $Gate.Message; Status = 'Failed' } }
    }

    if ([string]::IsNullOrWhiteSpace([string]$Gate.Reason)) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'reason is required.'
        return [HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'reason is required.'; Status = 'Failed'; AuditId = $AuditId } }
    }

    # Refuse any ResetSP / resetSP / reset field in body or query (never forward to Set-CIPPCPVConsent).
    $ResetFieldNames = @('ResetSP', 'resetSP', 'reset')
    foreach ($Name in $ResetFieldNames) {
        $InBody = $null -ne $Request.Body -and (
            ($Request.Body -is [hashtable] -and $Request.Body.ContainsKey($Name)) -or
            ($Request.Body.PSObject.Properties.Name -contains $Name)
        )
        $InQuery = $null -ne $Request.Query -and (
            ($Request.Query -is [hashtable] -and $Request.Query.ContainsKey($Name)) -or
            ($Request.Query.PSObject.Properties.Name -contains $Name)
        )
        if ($InBody -or $InQuery) {
            $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result "Refused: $Name is not allowed on ExecTenantCPVRefresh."
            return [HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = @{ Results = "Refused: $Name is not allowed on ExecTenantCPVRefresh. Service principal reset is prohibited."; Status = 'Failed'; AuditId = $AuditId }
            }
        }
    }

    $TenantRaw = $Request.Body.tenantFilter
    if ($null -eq $TenantRaw -or "$TenantRaw" -eq '') { $TenantRaw = $Request.Query.tenantFilter }

    # Tenant-group selectors arrive as objects with type Group (or arrays containing them).
    $TenantItems = @($TenantRaw)
    $IsTenantGroup = $false
    foreach ($Item in $TenantItems) {
        if ($null -eq $Item) { continue }
        if ($Item -isnot [string] -and "$($Item.type)" -eq 'Group') {
            $IsTenantGroup = $true
            break
        }
    }
    if ($IsTenantGroup) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: tenant groups are not allowed.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ Results = 'Refused: ExecTenantCPVRefresh requires a single tenant. Tenant groups are not allowed.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }

    $TenantFilter = [string]($TenantItems | Select-Object -First 1)
    if ($TenantItems.Count -gt 1 -or $TenantFilter -eq 'AllTenants') {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: AllTenants / multi-tenant selectors are not allowed.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ Results = 'Refused: ExecTenantCPVRefresh requires a single tenant. AllTenants is not allowed.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }
    if ($TenantFilter -eq 'PartnerTenant' -or ($env:TenantID -and $TenantFilter -eq $env:TenantID)) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: partner tenant is not allowed.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ Results = 'Refused: ExecTenantCPVRefresh cannot target the partner tenant.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }

    $Tenant = Get-Tenants -TenantFilter $TenantFilter -IncludeErrors | Select-Object -First 1
    if (-not $Tenant) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Gate.Tenant -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: unknown tenant.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::NotFound
            Body       = @{ Results = 'Refused: tenant not found.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }
    if ($Tenant.customerId -eq $env:TenantID -or $Tenant.defaultDomainName -eq 'PartnerTenant') {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Tenant.customerId -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: partner tenant is not allowed.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ Results = 'Refused: ExecTenantCPVRefresh cannot target the partner tenant.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }
    if ($Tenant.delegatedPrivilegeStatus -eq 'directTenant') {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $Tenant.customerId -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -DryRun $Gate.WhatIf -Result 'Refused: directTenant is not allowed.'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::BadRequest
            Body       = @{ Results = 'Refused: ExecTenantCPVRefresh does not apply to directTenant privilege.'; Status = 'Failed'; AuditId = $AuditId }
        }
    }

    $CustomerId = [string]$Tenant.customerId
    $Before = Get-CIPPCPVTenantState -CustomerId $CustomerId
    $WhatIfPlan = @(
        [pscustomobject]@{
            Step        = 'Set-CIPPCPVConsent'
            ResetSP     = $false
            Condition   = 'Only when the CIPP-SAM service principal is missing'
            WillRun     = -not [bool]$Before.ServicePrincipalExists
        }
        [pscustomobject]@{
            Step    = 'Add-CIPPApplicationPermission'
            Access  = 'CIPPDefaults'
            WillRun = $true
        }
        [pscustomobject]@{
            Step    = 'Add-CIPPDelegatedPermission'
            Access  = 'CIPPDefaults'
            WillRun = $true
        }
        [pscustomobject]@{
            Step    = 'Set-CIPPSAMAdminRoles'
            WillRun = $true
        }
        [pscustomobject]@{
            Step    = 'Save-CIPPCPVTenantRow'
            WillRun = $true
        }
    )

    if ($Gate.WhatIf) {
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $CustomerId -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $true -Result 'DryRun'
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant.defaultDomainName -message "DryRun CPV refresh preview for $($Tenant.displayName)." -Sev 'Info'
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @{
                Results    = "Would refresh CPV permissions for $($Tenant.displayName) without resetting the service principal."
                Status     = 'DryRun'
                AuditId    = $AuditId
                Before     = $Before
                After      = $null
                WhatIfPlan = $WhatIfPlan
            }
        }
    }

    $Cooldown = Test-CIPPGuardedWriteCooldown -Endpoint $APIName -Tenant $CustomerId -CooldownMinutes 10
    if (-not $Cooldown.Ok) {
        $Headers = @{ 'Retry-After' = [string]$Cooldown.RetryAfter }
        $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $CustomerId -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -DryRun $false -Result $Cooldown.Message
        return [HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::TooManyRequests
            Headers    = $Headers
            Body       = @{ Results = $Cooldown.Message; Status = 'Failed'; AuditId = $AuditId; Before = $Before; After = $null; WhatIfPlan = @() }
        }
    }

    Set-CIPPGuardedWriteCooldown -Endpoint $APIName -Tenant $CustomerId

    $Refresh = Invoke-CIPPCPVNoResetRefresh -CustomerId $CustomerId -DefaultDomainName $Tenant.defaultDomainName -DisplayName $Tenant.displayName -ConsentRow $Before.CpvTenantRow -ServicePrincipalMissing (-not [bool]$Before.ServicePrincipalExists) -Headers $Request.Headers

    # The refresh has already been applied, so the audit record must be written even if the
    # post-refresh read fails. Otherwise the change goes unaudited.
    $After = $null
    try {
        $After = Get-CIPPCPVTenantState -CustomerId $CustomerId
    } catch {
        Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant.defaultDomainName -message "Post-refresh state read failed for $($Tenant.displayName): $($_.Exception.Message)" -Sev 'Warning'
    }
    $AuditId = Add-CIPPGuardedWriteAudit -Endpoint $APIName -Tenant $CustomerId -Ticket $Gate.Ticket -Caller $Gate.Caller -Request $Request.Body -Before $Before -After $After -DryRun $false -Result $Refresh.Status
    Write-LogMessage -headers $Request.Headers -API $APIName -tenant $Tenant.defaultDomainName -message "CPV refresh for $($Tenant.displayName): $($Refresh.Status)." -Sev $(if ($Refresh.Status -eq 'Success') { 'Info' } else { 'Warning' })

    # A refresh that did not succeed must not return 200: callers that read only the status
    # code would treat a failed permissions refresh as a success.
    $HttpStatus = if ($Refresh.Status -eq 'Success') { [HttpStatusCode]::OK } else { [HttpStatusCode]::InternalServerError }
    return [HttpResponseContext]@{
        StatusCode = $HttpStatus
        Body       = @{
            Results    = $Refresh.Results
            Status     = $Refresh.Status
            AuditId    = $AuditId
            Before     = $Before
            After      = $After
            WhatIfPlan = $WhatIfPlan
        }
    }
}
