function Test-CIPPOutboundSpamFilterInput {
    <#
    .SYNOPSIS
        Validates outbound spam filter input parameters.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string]$Name,
        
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
    
    if ($null -ne $RecipientLimitExternalPerHour) {
        if ($RecipientLimitExternalPerHour -isnot [int]) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitExternalPerHour must be an integer.' }
        }
        if ($RecipientLimitExternalPerHour -lt 0 -or $RecipientLimitExternalPerHour -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitExternalPerHour must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $RecipientLimitInternalPerHour) {
        if ($RecipientLimitInternalPerHour -isnot [int]) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitInternalPerHour must be an integer.' }
        }
        if ($RecipientLimitInternalPerHour -lt 0 -or $RecipientLimitInternalPerHour -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitInternalPerHour must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $RecipientLimitPerDay) {
        if ($RecipientLimitPerDay -isnot [int]) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitPerDay must be an integer.' }
        }
        if ($RecipientLimitPerDay -lt 0 -or $RecipientLimitPerDay -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitPerDay must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $Priority) {
        if ($Priority -isnot [int]) {
            $Parsed = 0
            if (-not [int]::TryParse("$Priority", [ref]$Parsed)) {
                return [pscustomobject]@{ Ok = $false; Message = 'Priority must be an integer.' }
            }
            $Priority = $Parsed
        }
        if ($Priority -lt 0) {
            return [pscustomobject]@{ Ok = $false; Message = 'Priority must be 0 or greater.' }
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
