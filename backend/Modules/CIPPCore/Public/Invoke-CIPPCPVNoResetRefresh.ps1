function Invoke-CIPPCPVNoResetRefresh {
    <#
    .SYNOPSIS
        Apply CIPP-SAM permissions for one tenant without resetting the service principal.
    .DESCRIPTION
        Calls Set-CIPPCPVConsent -ResetSP $false only when the CIPP-SAM service principal is missing,
        then Add-CIPPApplicationPermission / Add-CIPPDelegatedPermission with CIPPDefaults, then
        Set-CIPPSAMAdminRoles. Persists the cpvtenants row via Save-CIPPCPVTenantRow. Never calls
        Partner Center applicationconsents DELETE or Set-CIPPCPVConsent -ResetSP $true.
        Result strings matching ^Failed to mark Status Failed.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$CustomerId,

        [string]$DefaultDomainName,

        [string]$DisplayName,

        $ConsentRow,

        [bool]$ServicePrincipalMissing = $false,

        $Headers
    )

    $Status = 'Failed'
    $FailureMessage = $null
    $Results = [System.Collections.Generic.List[string]]::new()
    $ConsentAttempted = $false
    $Attempts = if ($ConsentRow.ConsentAttempts) { [int]$ConsentRow.ConsentAttempts } else { 0 }
    $ResetSP = $false

    try {
        if ($ServicePrincipalMissing) {
            $ConsentAttempted = $true
            Write-Information "Adding CPV permissions (no reset) for $CustomerId"
            $ConsentResults = @(Set-CIPPCPVConsent -Tenantfilter $CustomerId -ResetSP $false -Headers $Headers)
            foreach ($Item in $ConsentResults) {
                if ($null -ne $Item -and "$Item" -ne '') { $Results.Add("$Item") }
            }
        }

        Write-Information "Updating application and delegated permissions for $CustomerId"
        # Each step is isolated: a throw in one must not skip the others or the admin-role push.
        try {
            $AppResults = @(Add-CIPPApplicationPermission -RequiredResourceAccess 'CIPPDefaults' -ApplicationId $env:ApplicationID -tenantfilter $CustomerId)
        } catch {
            $AppResults = @("Failed to apply application permissions: $($_.Exception.Message)")
        }
        try {
            $DelegatedResults = @(Add-CIPPDelegatedPermission -RequiredResourceAccess 'CIPPDefaults' -ApplicationId $env:ApplicationID -tenantfilter $CustomerId)
        } catch {
            $DelegatedResults = @("Failed to apply delegated permissions: $($_.Exception.Message)")
        }
        foreach ($Item in (@($AppResults) + @($DelegatedResults))) {
            if ($null -ne $Item -and "$Item" -ne '') { $Results.Add("$Item") }
        }

        # Matches the queue: service principal creation failures are not permission failures.
        $PermissionFailures = @($Results | Where-Object { $_ -match '^Failed to' -and $_ -notmatch 'Failed to create service principal' })
        if ($PermissionFailures.Count -gt 0) {
            $Status = 'Failed'
            $FailureMessage = ($PermissionFailures -join '; ')
        } else {
            $Status = 'Success'
        }

        if ($CustomerId -ne $env:TenantID -and $DefaultDomainName -ne 'PartnerTenant') {
            Write-Information "Pushing CIPP-SAM admin roles for $CustomerId"
            try {
                $SamResults = @(Set-CIPPSAMAdminRoles -TenantFilter $CustomerId)
                foreach ($Item in $SamResults) {
                    if ($null -ne $Item -and "$Item" -ne '') { $Results.Add("$Item") }
                }
                $SamFailures = @($SamResults | Where-Object { $_ -match '^Failed to' })
                if ($SamFailures.Count -gt 0 -and $Status -eq 'Success') {
                    $Status = 'Failed'
                    $FailureMessage = ($SamFailures -join '; ')
                }
            } catch {
                $SamRoleError = Get-CippException -Exception $_
                Write-Information "Failed to set CIPP-SAM admin roles for $DisplayName`: $($_.Exception.Message)"
                Write-LogMessage -tenant $DefaultDomainName -tenantId $CustomerId -message "Failed to set CIPP-SAM admin roles for $DisplayName - $($_.Exception.Message)" -Sev 'Warning' -API 'ExecTenantCPVRefresh' -LogData $SamRoleError -Headers $Headers
                $Results.Add("Failed to set CIPP-SAM admin roles: $($_.Exception.Message)")
                if ($Status -eq 'Success') {
                    $Status = 'Failed'
                    $FailureMessage = "Set-CIPPSAMAdminRoles: $($_.Exception.Message)"
                }
            }
        }
    } catch {
        Write-Information "Error updating permissions for $DisplayName`: $($_.Exception.Message)"
        Write-LogMessage -tenant $DefaultDomainName -tenantId $CustomerId -message "Error updating permissions for $DisplayName - $($_.Exception.Message)" -Sev 'Error' -API 'ExecTenantCPVRefresh' -LogData (Get-CippException -Exception $_) -Headers $Headers
        $Status = 'Failed'
        if (-not $FailureMessage) {
            $FailureMessage = $_.Exception.Message
        }
        $Results.Add("Failed to refresh CPV permissions: $($_.Exception.Message)")
    } finally {
        try {
            $null = Save-CIPPCPVTenantRow -CustomerId $CustomerId -Status $Status -FailureMessage $FailureMessage -ConsentRow $ConsentRow -ConsentAttempted $ConsentAttempted -Attempts $Attempts -ResetSP $ResetSP
        } catch {
            # A refresh whose row was not saved must not report Success: the stored state is stale.
            Write-Information "Failed to persist cpvtenants row for $DisplayName`: $($_.Exception.Message)"
            Write-LogMessage -tenant $DefaultDomainName -tenantId $CustomerId -message "Failed to persist cpvtenants row for $DisplayName - $($_.Exception.Message)" -Sev 'Error' -API 'ExecTenantCPVRefresh' -LogData (Get-CippException -Exception $_) -Headers $Headers
            $Status = 'Failed'
            $FailureMessage = if ($FailureMessage) { "$FailureMessage; Failed to persist cpvtenants row: $($_.Exception.Message)" } else { "Failed to persist cpvtenants row: $($_.Exception.Message)" }
            $Results.Add("Failed to persist cpvtenants row: $($_.Exception.Message)")
        }
    }

    return [pscustomobject]@{
        Results         = @($Results)
        Status          = $Status
        FailureMessage  = $FailureMessage
        ConsentAttempted = $ConsentAttempted
        ResetSP         = $ResetSP
    }
}
