function Invoke-ExecExtensionsConfig {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.Extension.ReadWrite
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object]$Request,

        [Parameter(Mandatory = $false)]
        [object]$TriggerMetadata
    )
    $APIName = $Request.Params.CIPPEndpoint
    $Headers = $Request.Headers


    $Body = [PSCustomObject]$Request.Body

    # Each top-level key that carries a new APIKey becomes the Key Vault secret name, so only known
    # extension names may be written; anything else could overwrite RefreshToken, ApplicationSecret,
    # SAM certificate or per-tenant refresh-token secrets.
    $AllowedExtensionSecretNames = @('Sherweb', 'Pax8', 'Gradient', 'NinjaOne', 'PWPush', 'HIBP', 'CFZTNA', 'GitHub')
    $RejectedSecretNames = @($Body.PSObject.Properties.Name | Where-Object {
            $Body.$_.APIKey -and $Body.$_.APIKey -ne 'SentToKeyVault' -and $AllowedExtensionSecretNames -notcontains $_
        })
    if ($RejectedSecretNames.Count -gt 0) {
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message "Blocked extension API key write to non-extension secret name(s): $($RejectedSecretNames -join ', ')" -Sev 'Alert'
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = [pscustomobject]@{ Results = "API keys can only be stored for known extensions; refused: $($RejectedSecretNames -join ', ')" }
            })
    }

    $RetiredNames = @($Body.PSObject.Properties.Name | Where-Object { $_ -in @('HaloPSA', 'Hudu') })
    if ($RetiredNames.Count -gt 0) {
        return ([HttpResponseContext]@{
                StatusCode = [HttpStatusCode]::BadRequest
                Body       = [pscustomobject]@{ Results = "These integrations have been removed and cannot be configured: $($RetiredNames -join ', ')" }
            })
    }

    $StatusCode = [HttpStatusCode]::OK
    $Results = try {
        # Check if NinjaOne URL is set correctly and the instance has at least version 5.6
        if ($Body.NinjaOne.Enabled -eq $true) {
            $AllowedNinjaHostnames = @(
                'app.ninjarmm.com',
                'eu.ninjarmm.com',
                'oc.ninjarmm.com',
                'ca.ninjarmm.com',
                'us2.ninjarmm.com'
            )
            $SetNinjaHostname = $Body.NinjaOne.Instance -replace '/ws', '' -replace 'https://', ''
            if ($AllowedNinjaHostnames -notcontains $SetNinjaHostname) {
                "Error: NinjaOne URL is not allowed. Allowed hostnames are: $($AllowedNinjaHostnames -join ', ')"
            }
        }

        $ScheduleParameters = @{}

        $Table = Get-CIPPTable -TableName Extensionsconfig
        foreach ($APIKey in $Body.PSObject.Properties.Name) {
            Write-Information "Working on $APIKey"
            if ($Body.$APIKey.APIKey -eq 'SentToKeyVault' -or $Body.$APIKey.APIKey -eq '') {
                Write-Information 'Not sending to keyvault. Key previously set or left blank.'
            } else {
                Write-Information 'writing API Key to keyvault, and clearing.'
                Write-Information "$env:WEBSITE_DEPLOYMENT_ID"
                if ($Body.$APIKey.APIKey) {
                    Set-ExtensionAPIKey -Extension $APIKey -APIKey $Body.$APIKey.APIKey
                }
                if ($Body.$APIKey.PSObject.Properties.Name -notcontains 'APIKey') {
                    $Body.$APIKey | Add-Member -MemberType NoteProperty -Name APIKey -Value 'SentToKeyVault'
                } else {
                    $Body.$APIKey.APIKey = 'SentToKeyVault'
                }
            }
            $Body.$APIKey = $Body.$APIKey | Select-Object * -ExcludeProperty ResetPassword
        }
        $Body = $Body | Select-Object * -ExcludeProperty APIKey, Enabled | ConvertTo-Json -Depth 10 -Compress
        $Config = @{
            'PartitionKey' = 'CippExtensions'
            'RowKey'       = 'Config'
            'config'       = [string]$Body
        }

        Add-CIPPAzDataTableEntity @Table -Entity $Config -Force | Out-Null

        #Write-Information ($Request.Headers | ConvertTo-Json)
        $AddObject = @{
            PartitionKey = 'InstanceProperties'
            RowKey       = 'CIPPURL'
            Value        = [string]([System.Uri]$Headers.'x-ms-original-url').Host
        }
        Write-Information ($AddObject | ConvertTo-Json -Compress)
        $ConfigTable = Get-CIPPTable -tablename 'Config'
        Add-AzDataTableEntity @ConfigTable -Entity $AddObject -Force | Out-Null

        if ($ScheduleParameters.Count -gt 0) {
            Register-CIPPExtensionScheduledTasks @ScheduleParameters
        }
        Register-CIPPExtensionScheduledTasks
        $Result = "Successfully saved the extension configuration. $AddedText"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result.Trim() -Sev 'Info'
        $Result
    } catch {
        $Result = "Failed to save the extensions configuration: $($_.Exception.message) Linenumber: $($_.InvocationInfo.ScriptLineNumber)"
        Write-LogMessage -headers $Headers -API $APIName -tenant 'Global' -message $Result -Sev 'Error'
        $StatusCode = [HttpStatusCode]::InternalServerError
        $Result
    }



    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = @{'Results' = $Results }
        })

}
