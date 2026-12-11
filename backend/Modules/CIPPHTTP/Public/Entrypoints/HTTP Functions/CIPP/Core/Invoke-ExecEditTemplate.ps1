function Invoke-ExecEditTemplate {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.Core.ReadWrite
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $APIName = $Request.Params.CIPPEndpoint
    $StatusCode = [HttpStatusCode]::OK
    try {
        $Table = Get-CippTable -tablename 'templates'
        $guid = $request.Body.id ? $request.Body.id : $request.Body.GUID
        $JSON = ConvertTo-Json -Compress -Depth 100 -InputObject ($request.Body | Select-Object * -ExcludeProperty GUID, source, isSynced, package)
        $Type = $request.Query.Type ?? $Request.Body.Type
        if ($Type -isnot [string] -or [string]::IsNullOrWhiteSpace($Type)) {
            throw [System.ArgumentException]::new("Type must be a single non-empty string (arrays are not accepted).")
        }

        if ($Type -eq 'IntuneTemplate') {
            Write-Host 'Intune Template'
            $SafeGUID = ConvertTo-CIPPODataFilterValue -Value $GUID -Type String
            $Template = Get-CIPPAzDataTableEntity @Table -Filter "PartitionKey eq 'IntuneTemplate' and RowKey eq '$SafeGUID'"
            $OriginalJSON = $Template.JSON

            $TemplateData = $Template.JSON | ConvertFrom-Json
            $TemplateType = $TemplateData.Type

            if ($Template.SHA) {
                $NewGuid = [guid]::NewGuid().ToString()
            } else {
                $NewGuid = $GUID
            }
            $PayloadChanged = [bool]$Request.Body.parsedRAWJson
            if ($PayloadChanged) {
                # Not every type requires @odata.type, so losing it is only definitely wrong when the
                # stored policy had one. Set-CIPPIntuneTemplate validates the rest.
                $Incoming = $Request.Body.parsedRAWJson
                $Stored = $TemplateData.RAWJson | ConvertFrom-Json -Depth 100 -ErrorAction SilentlyContinue

                if ($Stored.'@odata.type' -and -not $Incoming.'@odata.type') {
                    throw [System.ArgumentException]::new("The submitted policy is missing its '@odata.type' and was not saved, because it would no longer deploy.")
                }

                $RawJSON = ConvertTo-Json -Compress -Depth 100 -InputObject $Incoming
            } else {
                $RawJSON = $TemplateData.RAWJson
            }

            # Extract display name — different policy types use different fields inside RAWJson
            $ParsedRaw = $RawJSON | ConvertFrom-Json -ErrorAction SilentlyContinue
            $DisplayName = $Request.Body.displayName ?? $ParsedRaw.displayName ?? $ParsedRaw.name ?? $TemplateData.Displayname

            # Sync the resolved display name back into the RAWJson so it stays consistent
            if ($ParsedRaw -and $DisplayName) {
                # Property casing varies by policy type (displayName vs name)
                $rawProps = $ParsedRaw.PSObject.Properties.Name
                if ($rawProps -contains 'displayName') {
                    $ParsedRaw.displayName = $DisplayName
                }
                if ($rawProps -contains 'name') {
                    $ParsedRaw.name = $DisplayName
                }
                $RawJSON = ConvertTo-Json -Compress -Depth 100 -InputObject $ParsedRaw
            }

            $IntuneTemplate = @{
                GUID           = $NewGuid
                RawJson        = $RawJSON
                DisplayName    = $DisplayName
                Description    = $Request.Body.description ?? $TemplateData.Description
                templateType   = $TemplateType
                Package        = $Template.Package
                Headers        = $Request.Headers
                PayloadChanged = $PayloadChanged
            }
            Set-CIPPIntuneTemplate @IntuneTemplate
        } else {
            # Only the template types this generic editor is meant to save may be written here.
            # Unknown or policy partitions (JIT/PIM/standards/app-approval) use dedicated writers.
            $EditablePartitions = @(
                'CATemplate'
                'TransportTemplate'
                'ExConnectorTemplate'
                'GroupTemplate'
                'AppTemplate'
                'ContactTemplate'
                'SharePointTemplate'
                'AssignmentFilterTemplate'
                'IntuneReusableSettingTemplate'
                'DlpCompliancePolicyTemplate'
                'RetentionCompliancePolicyTemplate'
                'SensitivityLabelTemplate'
                'SensitiveInfoTypeTemplate'
                'UserDefaultTemplate'
                'ReportBuilderTemplate'
                'BaselineTemplate'
                'CustomTest'
                'Other'
            )
            if ($Type -notin $EditablePartitions) {
                throw [System.UnauthorizedAccessException]::new("PartitionKey '$Type' cannot be edited through ExecEditTemplate. Use the dedicated management endpoint.")
            }
            # CIPP.Core.ReadWrite alone must not rewrite another team's policy templates. Require
            # the same permission the dedicated writer for that partition uses (or superadmin).
            $PartitionRequiredPermission = @{
                'CATemplate'                         = 'Tenant.ConditionalAccess.ReadWrite'
                'TransportTemplate'                  = 'Exchange.TransportRule.ReadWrite'
                'ExConnectorTemplate'                = 'Exchange.Connector.ReadWrite'
                'ContactTemplate'                    = 'Exchange.Contact.ReadWrite'
                'GroupTemplate'                      = 'Identity.Group.ReadWrite'
                'AppTemplate'                        = 'Tenant.Application.ReadWrite'
                'SharePointTemplate'                 = 'Sharepoint.Site.ReadWrite'
                'AssignmentFilterTemplate'           = 'Endpoint.MEM.ReadWrite'
                'IntuneReusableSettingTemplate'      = 'Endpoint.MEM.ReadWrite'
                'DlpCompliancePolicyTemplate'        = 'Exchange.Compliance.ReadWrite'
                'RetentionCompliancePolicyTemplate'  = 'Exchange.Compliance.ReadWrite'
                'SensitivityLabelTemplate'           = 'Exchange.Compliance.ReadWrite'
                'SensitiveInfoTypeTemplate'          = 'Exchange.Compliance.ReadWrite'
                'UserDefaultTemplate'                = 'Identity.User.ReadWrite'
                'ReportBuilderTemplate'              = 'CIPP.AppSettings.ReadWrite'
                'BaselineTemplate'                   = 'Tenant.Standards.ReadWrite'
                'CustomTest'                         = 'CIPP.AppSettings.ReadWrite'
                'Other'                              = 'CIPP.SuperAdmin.ReadWrite'
            }
            $RequiredPermission = $PartitionRequiredPermission[$Type]
            $CallingUser = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($Request.Headers.'x-ms-client-principal')) | ConvertFrom-Json
            if (($CallingUser.userRoles | Measure-Object).Count -eq 2 -and $CallingUser.userRoles -contains 'authenticated' -and $CallingUser.userRoles -contains 'anonymous') {
                $CallingUser = Test-CIPPAccessUserRole -User $CallingUser
            }
            $IsSuperAdmin = $CallingUser.userRoles -contains 'superadmin' -or $CallingUser.userRoles -contains 'admin'
            if (-not $IsSuperAdmin -and $RequiredPermission) {
                $PermissionSets = @(foreach ($RoleName in @($CallingUser.userRoles)) {
                        try { Get-CIPPRolePermissions -RoleName $RoleName } catch { $null }
                    }) | Where-Object { $_ }
                $HasRequired = @($PermissionSets | Where-Object { @($_.Permissions) -contains $RequiredPermission }).Count -gt 0
                if (-not $HasRequired) {
                    throw [System.UnauthorizedAccessException]::new("Editing '$Type' requires $RequiredPermission (or admin/superadmin).")
                }
            }
            $Entity = @{
                JSON         = "$JSON"
                RowKey       = "$GUID"
                PartitionKey = "$Type"
                GUID         = "$GUID"
                SHA          = ''
            }
            Add-CIPPAzDataTableEntity @Table -Entity $Entity -OperationType 'UpsertMerge'
            Write-LogMessage -headers $Request.Headers -API $APINAME -tenant 'Global' -message "Edited template $($Request.Body.name) with GUID $GUID" -Sev 'Info'
        }
        $body = [pscustomobject]@{ 'Results' = 'Successfully saved the template' }

    } catch {
        Write-LogMessage -headers $Request.Headers -API $APINAME -tenant 'Global' -message "Failed to edit template: $($_.Exception.Message)" -Sev 'Error'
        $body = [pscustomobject]@{'Results' = "Editing template failed: $($_.Exception.Message)" }
        $StatusCode = Get-CippErrorStatusCode -ErrorRecord $_
    }


    return ([HttpResponseContext]@{
            StatusCode = $StatusCode
            Body       = $body
        })

}
