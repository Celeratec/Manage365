function Test-CIPPOutboundSpamFilterInput {
    <#
    .SYNOPSIS
        Validates outbound spam filter input parameters.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $Name,
        
        [Parameter(Mandatory = $false)]
        [string]$Identity,
        
        [Parameter(Mandatory = $false)]
        $RecipientLimitExternalPerHour,
        
        [Parameter(Mandatory = $false)]
        $RecipientLimitInternalPerHour,
        
        [Parameter(Mandatory = $false)]
        $RecipientLimitPerDay,
        
        [Parameter(Mandatory = $false)]
        $Priority,
        
        [Parameter(Mandatory = $false)]
        $NotifyOutboundSpamRecipients,
        
        [Parameter(Mandatory = $false)]
        $BccSuspiciousOutboundAdditionalRecipients,
        
        [Parameter(Mandatory = $false)]
        $From,
        
        [Parameter(Mandatory = $false)]
        $SenderDomainIs,
        
        [Parameter(Mandatory = $false)]
        $FromMemberOf,
        
        [Parameter(Mandatory = $false)]
        [string[]]$AcceptedDomains
    )
    
    if ($Name -is [System.Collections.IList]) {
        if ($Name.Count -ne 1 -or $Name[0] -isnot [string] -or [string]::IsNullOrWhiteSpace($Name[0])) {
            return [pscustomobject]@{ Ok = $false; Message = 'Name must be a single string.' }
        }
        $Name = $Name[0]
    }
    if ($null -ne $Name -and ($Name -isnot [string] -or ($Name.Length -gt 0 -and [string]::IsNullOrWhiteSpace($Name)))) {
        return [pscustomobject]@{ Ok = $false; Message = 'Name must be a single string.' }
    }

    if ($Name) {
        if ($Name.Length -eq 0 -or $Name.Length -gt 256) {
            return [pscustomobject]@{ Ok = $false; Message = 'Name must be 1 to 256 characters.' }
        }
        if ($Name -match '[\*\?\[\]]') {
            return [pscustomobject]@{ Ok = $false; Message = 'Name cannot contain wildcards (*, ?, [, ]).' }
        }
        if ($Name -match '[\x00-\x1F\x7F]') {
            return [pscustomobject]@{ Ok = $false; Message = 'Name cannot contain control characters.' }
        }
    }
    
    if ($Identity) {
        if ($Identity.Length -eq 0 -or $Identity.Length -gt 256) {
            return [pscustomobject]@{ Ok = $false; Message = 'Identity must be 1 to 256 characters.' }
        }
        if ($Identity -match '[\*\?\[\]]') {
            return [pscustomobject]@{ Ok = $false; Message = 'Identity cannot contain wildcards (*, ?, [, ]).' }
        }
        if ($Identity -match '[\x00-\x1F\x7F]') {
            return [pscustomobject]@{ Ok = $false; Message = 'Identity cannot contain control characters.' }
        }
    }
    
    $NumericFields = [ordered]@{
        RecipientLimitExternalPerHour = $RecipientLimitExternalPerHour
        RecipientLimitInternalPerHour = $RecipientLimitInternalPerHour
        RecipientLimitPerDay          = $RecipientLimitPerDay
        Priority                      = $Priority
    }
    foreach ($Field in $NumericFields.Keys) {
        $Value = $NumericFields[$Field]
        if ($null -eq $Value) { continue }

        # JSON numbers arrive as Int64; numeric strings are accepted too.
        $Parsed = 0
        $IsInteger = ($Value -is [int] -or $Value -is [long] -or $Value -is [string]) -and
            "$Value" -match '^[+-]?[0-9]+$' -and [int]::TryParse("$Value", [ref]$Parsed)
        if (-not $IsInteger) {
            return [pscustomobject]@{ Ok = $false; Message = "$Field must be an integer." }
        }
        if ($Field -eq 'Priority') {
            if ($Parsed -lt 0) {
                return [pscustomobject]@{ Ok = $false; Message = 'Priority must be 0 or greater.' }
            }
        } elseif ($Parsed -lt 0 -or $Parsed -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = "$Field must be between 0 and 10000." }
        }
    }
    
    $EmailPattern = '^[A-Za-z0-9!#$%&''*+/=?^_`{|}~-]+(\.[A-Za-z0-9!#$%&''*+/=?^_`{|}~-]+)*@[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'
    
    if ($NotifyOutboundSpamRecipients) {
        $Recipients = @($NotifyOutboundSpamRecipients)
        foreach ($Recipient in $Recipients) {
            $RecipientStr = [string]$Recipient
            if ($RecipientStr -notmatch $EmailPattern) {
                return [pscustomobject]@{ Ok = $false; Message = "Invalid email address: $RecipientStr" }
            }
            if ($AcceptedDomains -and $AcceptedDomains.Count -gt 0) {
                $Domain = $RecipientStr.Split('@')[1]
                if ($Domain -notin $AcceptedDomains) {
                    return [pscustomobject]@{ Ok = $false; Message = "External recipient not allowed without confirm flag: $RecipientStr" }
                }
            }
        }
    }
    
    if ($BccSuspiciousOutboundAdditionalRecipients) {
        $Recipients = @($BccSuspiciousOutboundAdditionalRecipients)
        foreach ($Recipient in $Recipients) {
            $RecipientStr = [string]$Recipient
            if ($RecipientStr -notmatch $EmailPattern) {
                return [pscustomobject]@{ Ok = $false; Message = "Invalid email address: $RecipientStr" }
            }
            if ($AcceptedDomains -and $AcceptedDomains.Count -gt 0) {
                $Domain = $RecipientStr.Split('@')[1]
                if ($Domain -notin $AcceptedDomains) {
                    return [pscustomobject]@{ Ok = $false; Message = "External BCC recipient not allowed without confirm flag: $RecipientStr" }
                }
            }
        }
    }
    
    if ($From) {
        $FromList = @($From)
        foreach ($Sender in $FromList) {
            $SenderStr = [string]$Sender
            if ($SenderStr -notmatch $EmailPattern) {
                return [pscustomobject]@{ Ok = $false; Message = "Invalid sender address: $SenderStr" }
            }
        }
    }
    
    if ($SenderDomainIs) {
        $Domains = @($SenderDomainIs)
        $DomainPattern = '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'
        foreach ($Domain in $Domains) {
            $DomainStr = [string]$Domain
            if ($DomainStr -notmatch $DomainPattern) {
                return [pscustomobject]@{ Ok = $false; Message = "Invalid domain: $DomainStr" }
            }
        }
    }
    
    if ($FromMemberOf) {
        $Groups = @($FromMemberOf)
        foreach ($Group in $Groups) {
            $GroupStr = [string]$Group
            if ([string]::IsNullOrWhiteSpace($GroupStr)) {
                return [pscustomobject]@{ Ok = $false; Message = 'FromMemberOf cannot contain empty values.' }
            }
        }
    }
    
    return [pscustomobject]@{ Ok = $true }
}
