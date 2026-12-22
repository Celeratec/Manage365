function Invoke-ListExtensionsConfig {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.Extension.Read
    .DESCRIPTION
        Lists the current CIPP extension configuration, including settings for NinjaOne and other integrations.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $Table = Get-CIPPTable -TableName Extensionsconfig
    try {
        $Config = (Get-CIPPAzDataTableEntity @Table).config
        if ($Config -and (Test-Json -Json $Config -ErrorAction SilentlyContinue)) {
            $Body = $Config | ConvertFrom-Json -Depth 10 -ErrorAction Stop
            # Retired integrations: a stored row must not advertise them as enabled to the UI.
            foreach ($Retired in @('HaloPSA', 'Hudu')) {
                $Body.PSObject.Properties.Remove($Retired)
            }
        } else {
            $Body = @{}
        }
    } catch {
        Write-Information (Get-CippException -Exception $_ | ConvertTo-Json)
        $Body = @{}
    }
    return [HttpResponseContext]@{
        StatusCode = [HttpStatusCode]::OK
        Body       = $body
    }

}
