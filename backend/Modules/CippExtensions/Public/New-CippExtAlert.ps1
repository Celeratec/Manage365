function New-CippExtAlert {
    [CmdletBinding()]
    param (
        [switch]$TestRun = $false,
        [pscustomobject]$Alert
    )
    # Get the current CIPP Alerts table and see what system is configured to receive alerts
    $Table = Get-CIPPTable -TableName Extensionsconfig
    $Configuration = (Get-CIPPAzDataTableEntity @Table).config | ConvertFrom-Json -Depth 10 -ErrorAction SilentlyContinue

    # Send-CIPPAlert treats any line without a Failed/Error prefix as delivered, so report
    # requests that no enabled provider can fulfil instead of returning nothing.
    if ($Alert.PsaTicketId -or "$($Alert.Reference)" -match '\[ID:\d+\]') {
        'Failed: no enabled PSA integration can add a note to an existing ticket'
    }

    $Delivered = $false
    foreach ($ConfigItem in $Configuration.psobject.properties.name) {
        switch ($ConfigItem) {
            'Gradient' {
                if ($Configuration.Gradient.enabled) {
                    New-GradientAlert -Title $Alert.AlertTitle -Description $Alert.AlertText -Client $Alert.TenantId
                    $Delivered = $true
                }
            }
        }
    }

    if (-not $Delivered) {
        'Failed: no enabled PSA integration is configured to receive alerts'
    }
}
