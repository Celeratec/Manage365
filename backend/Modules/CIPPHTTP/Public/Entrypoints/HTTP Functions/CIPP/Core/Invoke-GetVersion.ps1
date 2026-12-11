function Invoke-GetVersion {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.Core.Read
    .DESCRIPTION
        Compares the caller's reported CIPP version against the latest published release and reports whether the frontend or the API is out of date, alongside the hosting shape (hosting type, App Service SKU, runtime stack), the running Manage365 image tag, and the recorded version-update history.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)
    $CIPPVersion = $request.query.LocalVersion
    # Query strings are literal "true"; PowerShell's `"true" -eq $true` is False (bool→"True").
    $CleanupStale = [string]$request.query.CleanupStale -match '^(?i:true|1|yes)$'

    # If cleanup requested, remove stale version entries first
    if ($CleanupStale) {
        try {
            $VersionTable = Get-CippTable -tablename 'Version'
            $AllVersions = @(Get-CIPPAzDataTableEntity @VersionTable -Filter "PartitionKey eq 'Version'")
            $CurrentSite = [string]$env:WEBSITE_SITE_NAME

            foreach ($ver in $AllVersions) {
                $RemoveReason = $null

                # Offload Function Apps (proc / auditlog / standards / usertasks) are not used on the
                # single Linux container host; leftover Version rows only confuse the settings card.
                if (Test-CippOffloadFunctionApp -SiteName $ver.RowKey) {
                    $RemoveReason = 'legacy offload Function App'
                } elseif ($IsLinux -and $ver.RowKey -ne 'frontend' -and $ver.RowKey -ne $CurrentSite -and -not [string]::IsNullOrWhiteSpace($CurrentSite)) {
                    # Any other non-current site row on Linux is leftover multi-FA inventory.
                    $RemoveReason = 'legacy Function App row on Linux container host'
                } elseif ($ver.Version) {
                    try {
                        $semVer = [semver]$ver.Version
                        if ($semVer.Major -lt 7) {
                            $RemoveReason = 'pre-v7 version'
                        }
                    } catch {
                        $RemoveReason = 'invalid semver'
                    }
                }

                if ($RemoveReason) {
                    Write-Information "Removing stale version entry ($RemoveReason): $($ver.RowKey) = $($ver.Version)"
                    Remove-CIPPAzDataTableEntity @VersionTable -Entity $ver
                }
            }

            # Keep the current site's Version row aligned with the running API so Main API is not stuck on a cutover-era value.
            $APIVersion = $null
            try {
                $APIVersion = (Get-Content -Path (Join-Path $env:CIPPRootPath 'version_latest.txt') -TotalCount 1 -ErrorAction Stop).ToString().Trim()
            } catch {
                $APIVersion = [string]($env:APP_VERSION ?? '')
            }
            if (-not [string]::IsNullOrWhiteSpace($CurrentSite) -and -not [string]::IsNullOrWhiteSpace($APIVersion)) {
                Add-CIPPAzDataTableEntity @VersionTable -Entity ([pscustomobject]@{
                        PartitionKey = 'Version'
                        RowKey       = $CurrentSite
                        Version      = $APIVersion
                    }) -Force
                Write-Information "Upserted current site version entry: $CurrentSite = $APIVersion"
            }
        } catch {
            Write-Warning "Failed to cleanup stale versions: $($_.Exception.Message)"
        }
    }

    try {
        $Version = Assert-CippVersion -CIPPVersion $CIPPVersion
    } catch {
        # GitHub unreachable or rate-limited - the release comparison is unavailable, but the
        # hosting shape and update history below do not depend on it. Degrade instead of
        # failing the request, so a support-ticket paste still carries what we could read.
        $Version = [PSCustomObject]@{
            LocalCIPPVersion     = $CIPPVersion
            RemoteCIPPVersion    = 'Unknown'
            LocalCIPPAPIVersion  = $env:APP_VERSION ?? 'Unknown'
            RemoteCIPPAPIVersion = 'Unknown'
            OutOfDateCIPP        = $false
            OutOfDateCIPPAPI     = $false
            BackendVersions      = @()
        }
    }

    # Hosting shape for support tickets. Type, SKU and stack come from the environment;
    # the bound domains and resource group come from ARM via the shared helpers. All of it
    # is best effort - a failed lookup degrades to Unknown/empty rather than failing the
    # endpoint, so a ticket paste still tells us what we could not read.
    $SKU = [string]::IsNullOrWhiteSpace($env:WEBSITE_SKU) ? 'Unknown' : $env:WEBSITE_SKU
    $RuntimeStack = if ($env:WEBSITE_SKU -eq 'FlexConsumption') { 'Flex Consumption' } elseif ($IsLinux) { 'Linux' } else { 'Windows' }
    try { $ResourceGroup = Get-CIPPFunctionAppResourceGroup } catch { $ResourceGroup = $null }
    try { $SiteState = Get-CIPPSiteHostname -IncludeStatus } catch { $SiteState = $null }
    $Hosting = [PSCustomObject]@{
        HostingType          = $env:CIPP_HOSTED -eq 'true' ? 'CyberDrain-hosted' : 'Self-hosted'
        SKU                  = $SKU
        RuntimeStack         = $RuntimeStack
        ResourceGroup        = [string]::IsNullOrWhiteSpace($ResourceGroup) ? 'Unknown' : $ResourceGroup
        Domains              = @($SiteState.Hostnames)
        # False when ARM could not be queried and the list is a best-effort fallback
        # (or empty in local dev) rather than the site's full binding list.
        DomainsAuthoritative = [bool]$SiteState.Discovered
    }

    # Update history recorded at warmup by Update-CIPPVersionHistory. That table only
    # moves when APP_VERSION changes, so it stays on the last baseline bump. The running
    # Manage365 release is the image tag in version.json.
    $History = @(Get-CIPPVersionHistory)
    $ImageTag = Get-CIPPRunningImageTag

    $Version | Add-Member -NotePropertyName 'ImageTag' -NotePropertyValue $ImageTag -Force
    $Version | Add-Member -NotePropertyName 'Hosting' -NotePropertyValue $Hosting -Force
    $Version | Add-Member -NotePropertyName 'VersionHistory' -NotePropertyValue $History -Force
    $Version | Add-Member -NotePropertyName 'LastUpdate' -NotePropertyValue ($History.Count -gt 0 ? $History[0] : $null) -Force

    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = $Version
        })
}
