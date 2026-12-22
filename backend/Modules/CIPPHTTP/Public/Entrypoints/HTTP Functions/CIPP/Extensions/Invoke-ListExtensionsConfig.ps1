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
