function Invoke-ExecRestoreBackup {
    <#
    .FUNCTIONALITY
        Entrypoint
    .ROLE
        CIPP.AppSettings.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $StatusCode = [HttpStatusCode]::OK

    # Types natively supported by Azure Table Storage — preserve these as-is
    $AzureTableTypes = @(
        [string], [int], [long], [double], [bool], [datetime], [guid], [byte[]]
    )
    # Non-superadmins may only restore an explicit allow-list of operational tables. Everything else
    # (roles, API clients, scheduled tasks, tenant groups, scheduler config, etc.) is default-deny.
    $AllowedTablesForNonSuperAdmin = @(
        'CippReplacemap'
        'CustomPowershellScripts'
        'CustomData'
        'Config'
        'CommunityRepos'
        'Domains'
        'GraphPresets'
        'GDAPRoles'
        'GDAPRoleTemplates'
        'ExcludedLicenses'
        'templates'
        'standards'
        'WebhookRules'
        'TenantProperties'
        'Tenants'
    )
    $RestrictedTemplatePartitions = @('JITRoleTemplate', 'StandardsTemplateV2', 'AppApprovalTemplate')

    # Resolve the calling user's roles, including Entra group-based roles
    $CallingUser = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json
    if (($CallingUser.userRoles | Measure-Object).Count -eq 2 -and $CallingUser.userRoles -contains 'authenticated' -and $CallingUser.userRoles -contains 'anonymous') {
        $CallingUser = Test-CIPPAccessUserRole -User $CallingUser
    }
    $IsSuperAdmin = $CallingUser.userRoles -contains 'superadmin'

    try {
        if ($Request.Body.BackupName -like 'CIPPBackup_*') {
            # Use Get-CIPPBackup which already handles fetching from blob storage
            $Backup = Get-CIPPBackup -Type 'CIPP' -Name $Request.Body.BackupName
            if ($Backup) {
                $raw = $Backup.Backup
                $BackupData = $null

                # Get-CIPPBackup already fetches blob content, so raw should be JSON string
                try {
                    if ($raw -is [string]) {
                        $BackupData = $raw | ConvertFrom-Json -ErrorAction Stop
                    } else {
                        $BackupData = $raw | Select-Object * -ExcludeProperty ETag, Timestamp
                    }
                } catch {
                    throw "Failed to parse backup JSON: $($_.Exception.Message)"
                }

                $SelectedTypes = $Request.Body.SelectedTypes
                if ($SelectedTypes -and $SelectedTypes.Count -gt 0) {
                    $BackupData = $BackupData | Where-Object {
                        $item = $_
                        if ($item.table -eq 'templates') {
                            $typeKey = "templates:$($item.PartitionKey)"
                        } else {
                            $typeKey = $item.table
                        }
                        $SelectedTypes -contains $typeKey
                    }
                }
                $RestoredCount = 0
                $BackupData | ForEach-Object {
                    if ($_.table -like 'cache*') {
                        return
                    }
                    if ($_.table -eq 'Config' -and $_.PartitionKey -eq 'OffloadFunctions') {
                        return
                    }
                    if (-not $IsSuperAdmin -and $AllowedTablesForNonSuperAdmin -notcontains $_.table) {
                        Write-Information "Skipping table '$($_.table)' - not on the non-superadmin restore allow-list"
                        return
                    }
                    # Policy partitions in the shared templates table require superadmin.
                    if (-not $IsSuperAdmin -and $_.table -eq 'templates' -and $_.PartitionKey -in $RestrictedTemplatePartitions) {
                        Write-Information "Skipping restricted template partition '$($_.PartitionKey)' row '$($_.RowKey)' - user does not have superadmin rights"
                        return
                    }
                    $Table = Get-CippTable -tablename $_.table
                    $ht2 = @{}
                    $_.psobject.properties | Where-Object { $_.Name -ne 'table' } | ForEach-Object {
                        $val = $_.Value
                        $ht2[$_.Name] = if ($null -ne $val -and $AzureTableTypes -contains $val.GetType()) { $val } else { [string]$val }
                    }
                    $Table.Entity = $ht2
                    Add-AzDataTableEntity @Table -Force
                    $RestoredCount++
                }
                Write-LogMessage -headers $Request.Headers -API $APINAME -message "Restored backup $($Request.Body.BackupName) - $RestoredCount rows restored" -Sev 'Info'
                $body = @{
                    'Results' = "Successfully restored $RestoredCount rows from backup."
                } | ConvertTo-Json -Compress
            } else {
                $StatusCode = [HttpStatusCode]::NotFound
                $body = @{
                    error = "Backup not found: $($Request.Body.BackupName)"
                } | ConvertTo-Json -Compress
            }
        } else {
            $RestoredCount = 0
            foreach ($line in ($Request.body | Select-Object * -ExcludeProperty ETag, Timestamp)) {
                if ($line.table -like 'cache*') {
                    continue
                }
                if ($line.table -eq 'Config' -and $line.PartitionKey -eq 'OffloadFunctions') {
                    continue
                }
                if (-not $IsSuperAdmin -and $AllowedTablesForNonSuperAdmin -notcontains $line.table) {
                    Write-Information "Skipping table '$($line.table)' - not on the non-superadmin restore allow-list"
                    continue
                }
                if (-not $IsSuperAdmin -and $line.table -eq 'templates' -and $line.PartitionKey -in $RestrictedTemplatePartitions) {
                    Write-Information "Skipping restricted template partition '$($line.PartitionKey)' row '$($line.RowKey)' - user does not have superadmin rights"
                    continue
                }
                $Table = Get-CippTable -tablename $line.table
                $ht2 = @{}
                $line.psobject.properties | Where-Object { $_.Name -ne 'table' } | ForEach-Object {
                    $val = $_.Value
                    $ht2[$_.Name] = if ($null -ne $val -and $AzureTableTypes -contains $val.GetType()) { $val } else { [string]$val }
                }
                $Table.Entity = $ht2
                Add-AzDataTableEntity @Table -Force
                $RestoredCount++
            }
            Write-LogMessage -headers $Request.Headers -API $APINAME -message "Restored backup - $RestoredCount rows restored" -Sev 'Info'

            $body = @{
                'Results' = "Successfully restored $RestoredCount rows from backup."
            } | ConvertTo-Json -Compress
        }
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -headers $Request.Headers -API $APINAME -message "Failed to restore backup: $($ErrorMessage.NormalizedError)" -Sev 'Error' -LogData $ErrorMessage
        $StatusCode = [HttpStatusCode]::InternalServerError
        $body = @{
            error   = "Backup restore failed: $($ErrorMessage.NormalizedError)"
            details = @{
                operation      = 'RestoreBackup'
                backupName     = $Request.Body.BackupName
                innerException = $_.Exception.Message
            }
        } | ConvertTo-Json -Depth 5 -Compress
    }

    return ([HttpResponseContext]@{
            StatusCode  = $StatusCode
            ContentType = 'application/json'
            Body        = $body
        })

}
