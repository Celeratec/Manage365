function Invoke-ExecUpdateRefreshToken {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.ReadWrite
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '')]
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers
    $KV = Get-CippKeyVaultName

    try {
        # Handle refresh token update
        #make sure we get the latest authentication:
        $auth = Get-CIPPAuthentication
        $TenantId = [string]$Request.body.tenantId
        # tenantId is also used as the Key Vault / DevSecrets name for non-partner tenants.
        # Reject anything that is not a GUID so a caller cannot overwrite credential secrets
        # such as ApplicationSecret, SAMCertificate, SSOAppSecret, or RefreshToken.
        $ParsedTenantId = [guid]::Empty
        if ([string]::IsNullOrWhiteSpace($TenantId) -or -not [guid]::TryParse($TenantId, [ref]$ParsedTenantId)) {
            throw 'tenantId must be a tenant GUID; refusing to use it as a Key Vault secret name.'
        }
        $TenantId = $ParsedTenantId.ToString()
        $IsPartnerTenant = $env:TenantID -eq $TenantId

        if ($env:AzureWebJobsStorage -eq 'UseDevelopmentStorage=true' -or $env:NonLocalHostAzurite -eq 'true') {
            $DevSecretsTable = Get-CIPPTable -tablename 'DevSecrets'
            $Secret = Get-CIPPAzDataTableEntity @DevSecretsTable -Filter "PartitionKey eq 'Secret' and RowKey eq 'Secret'"
            if ($IsPartnerTenant) {
                $Secret | Add-Member -MemberType NoteProperty -Name 'RefreshToken' -Value $Request.body.refreshtoken -Force
                Set-Item -Path env:RefreshToken -Value $Request.body.refreshtoken -Force
            } else {
                $name = $TenantId -replace '-', '_'
                $Secret | Add-Member -MemberType NoteProperty -Name $name -Value $Request.body.refreshtoken -Force
                Set-Item -Path env:$name -Value $Request.body.refreshtoken -Force
            }
            Add-CIPPAzDataTableEntity @DevSecretsTable -Entity $Secret -Force
        } else {
            if ($IsPartnerTenant) {
                $null = Set-CippKeyVaultSecret -VaultName $kv -Name 'RefreshToken' -SecretValue (ConvertTo-SecureString -String $Request.body.refreshtoken -AsPlainText -Force)
                Set-Item -Path env:RefreshToken -Value $Request.body.refreshtoken -Force
            } else {
                Write-Information "$($env:TenantID) does not match $TenantId - adding a new secret for the tenant."
                $name = $TenantId
                try {
                    $null = Set-CippKeyVaultSecret -VaultName $kv -Name $name -SecretValue (ConvertTo-SecureString -String $Request.body.refreshtoken -AsPlainText -Force)
                    Set-Item -Path env:$name -Value $Request.body.refreshtoken -Force
                } catch {
                    Write-Information "Failed to set secret $name in KeyVault. $($_.Exception.Message)"
                    throw $_
                }
            }
        }

        # Cached access tokens were minted from the old refresh token; drop them so the new one takes effect now.
        # The partner token backs every GDAP tenant, a direct tenant's token only itself (cached under GUID or domain).
        if ($IsPartnerTenant) {
            $null = Clear-CippTokenCache
        } else {
            $null = Clear-CippTokenCache -TenantFilter $TenantId
        }
        $null = Set-CIPPCredentialVersion

        if ($IsPartnerTenant) {
            try {
                $Queue = New-CippQueueEntry -Name 'Update Permissions - Partner Tenant' -TotalTasks 1
                $TenantBatch = @([PSCustomObject]@{
                        defaultDomainName = 'PartnerTenant'
                        customerId        = $env:TenantID
                        displayName       = '*Partner Tenant'
                        FunctionName      = 'UpdatePermissionsQueue'
                        QueueId           = $Queue.RowKey
                    })
                $InputObject = [PSCustomObject]@{
                    OrchestratorName = 'UpdatePermissionsOrchestrator'
                    Batch            = @($TenantBatch)
                }
                $null = Start-CIPPOrchestrator -InputObject $InputObject
                Write-Information 'Started permissions update orchestrator for Partner Tenant'
            } catch {
                Write-Warning "Failed to start permissions orchestrator: $($_.Exception.Message)"
            }
        }

        if ($TenantId -eq $env:TenantID) {
            $TenantName = 'your partner tenant'
        } else {
            $TenantName = $TenantId
        }
        $Result = "Successfully updated the credentials for $($TenantName). You may continue to the next step, or add additional tenants if required."
        Write-LogMessage -headers $Headers -API $APIName -tenant $TenantId -message $Result -Sev 'Info'
        $Results = @{
            'resultText' = $Result
            'state'      = 'success'
        }

        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::OK
                Body       = $Results
            })
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        $Result = "Failed to update refresh token credentials. $($_.InvocationInfo.ScriptLineNumber): $($ErrorMessage.NormalizedError)"
        Write-LogMessage -headers $Headers -API $APIName -tenant $Request.body.tenantId -message $Result -Sev 'Error' -LogData $ErrorMessage
        $Results = [pscustomobject]@{
            'Results' = @{
                resultText = "Failed. $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.message)"
                state      = 'failed'
            }
        }

        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::InternalServerError
                Body       = $Results
            })

    }
}
