function Invoke-ExecCombinedSetupManual {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.SuperAdmin.ReadWrite
    .DESCRIPTION
        Writes manually supplied CIPP-SAM credentials (tenant ID, application ID, application
        secret, refresh token) to Key Vault (or the DevSecrets table in local Azurite mode).
        Split out from ExecCombinedSetup so manual credential replacement requires SuperAdmin.
    #>
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '')]
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $Results = [System.Collections.ArrayList]::new()
    $StatusCode = [HttpStatusCode]::OK
    try {
        $KV = Get-CippKeyVaultName

        if ($env:AzureWebJobsStorage -eq 'UseDevelopmentStorage=true' -or $env:NonLocalHostAzurite -eq 'true') {
            $DevSecretsTable = Get-CIPPTable -tablename 'DevSecrets'
            $Secret = Get-CIPPAzDataTableEntity @DevSecretsTable -Filter "PartitionKey eq 'Secret' and RowKey eq 'Secret'"
            if (!$Secret) {
                $Secret = [PSCustomObject]@{
                    'PartitionKey'      = 'Secret'
                    'RowKey'            = 'Secret'
                    'TenantId'          = ''
                    'RefreshToken'      = ''
                    'ApplicationId'     = ''
                    'ApplicationSecret' = ''
                }
                Add-CIPPAzDataTableEntity @DevSecretsTable -Entity $Secret -Force
            }

            if ($Request.Body.tenantId) { $Secret.TenantId = $Request.Body.tenantid }
            if ($Request.Body.applicationId) { $Secret.ApplicationId = $Request.Body.applicationId }
            if ($Request.Body.ApplicationSecret) { $Secret.ApplicationSecret = $Request.Body.ApplicationSecret }
            if ($Request.Body.RefreshToken) { $Secret.RefreshToken = $Request.Body.RefreshToken }
            Add-CIPPAzDataTableEntity @DevSecretsTable -Entity $Secret -Force
            $Results.add('Manual credentials have been set in the DevSecrets table.')
        } else {
            if ($Request.Body.tenantId) {
                Set-CippKeyVaultSecret -VaultName $KV -Name 'tenantid' -SecretValue (ConvertTo-SecureString -String $Request.Body.tenantId -AsPlainText -Force)
                $Results.add('Set tenant ID in Key Vault.')
            }
            if ($Request.Body.applicationId) {
                Set-CippKeyVaultSecret -VaultName $KV -Name 'applicationid' -SecretValue (ConvertTo-SecureString -String $Request.Body.applicationId -AsPlainText -Force)
                $Results.add('Set application ID in Key Vault.')
            }
            if ($Request.Body.applicationSecret) {
                Set-CippKeyVaultSecret -VaultName $KV -Name 'applicationsecret' -SecretValue (ConvertTo-SecureString -String $Request.Body.applicationSecret -AsPlainText -Force)
                $Results.add('Set application secret in Key Vault.')
            }
            if ($Request.Body.RefreshToken) {
                Set-CippKeyVaultSecret -VaultName $KV -Name 'refreshtoken' -SecretValue (ConvertTo-SecureString -String $Request.Body.RefreshToken -AsPlainText -Force)
                $Results.add('Set refresh token in Key Vault.')
            }
        }

        # A pasted secret has no known keyId, so stop attributing any app secret to this instance.
        if ($Request.Body.applicationSecret) {
            $ConfigTable = Get-CIPPTable -tablename 'Config'
            $AppCache = Get-CIPPAzDataTableEntity @ConfigTable -Filter "PartitionKey eq 'AppCache' and RowKey eq 'AppCache'"
            $null = Add-CIPPAzDataTableEntity @ConfigTable -Entity @{
                PartitionKey  = 'AppCache'
                RowKey        = 'AppCache'
                ApplicationId = [string]($Request.Body.applicationId ?? $AppCache.ApplicationId)
                SecretKeyId   = ''
            } -Force
            $null = Set-CIPPCredentialVersion
            Write-LogMessage -headers $Request.Headers -API ($Request.Params.CIPPEndpoint ?? 'CombinedSetupManual') -tenant 'Global' -message 'CIPP-SAM client secret replaced manually; its keyId is unknown to CIPP.' -Sev 'Alert'
        }
        $Results.add('Manual credentials setup has been completed.')
        $Results.add('Setup is now complete. You may navigate away from this page and start using CIPP.')
        # Force reauth so env vars update.
        $null = Get-CIPPAuthentication
    } catch {
        $Results = [pscustomobject]@{'Results' = "Failed. $($_.InvocationInfo.ScriptLineNumber):  $($_.Exception.message)"; severity = 'failed' }
        $StatusCode = [HttpStatusCode]::InternalServerError
    }

    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $Results
        })
}
