function ConvertTo-CIPPOutboundSpamFilterInt {
    <#
    .SYNOPSIS
        Parses an integer from int or numeric string for outbound spam filter limits.
    #>
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value -or "$Value" -eq '') {
        return [pscustomobject]@{ Ok = $true; Value = $null }
    }

    if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [int64]) {
        return [pscustomobject]@{ Ok = $true; Value = [int]$Value }
    }

    $Parsed = 0
    if ([int]::TryParse("$Value".Trim(), [ref]$Parsed)) {
        return [pscustomobject]@{ Ok = $true; Value = $Parsed }
    }

    return [pscustomobject]@{ Ok = $false; Value = $null }
}

function ConvertTo-CIPPOutboundSpamFilterName {
    <#
    .SYNOPSIS
        Accepts Name as a string or a single-element array.
    #>
    [CmdletBinding()]
    param($Name)

    if ($null -eq $Name) { return $null }

    if ($Name -is [System.Collections.IList] -and $Name -isnot [string] -and $Name -isnot [System.Collections.IDictionary]) {
        $Items = @($Name | Where-Object { $null -ne $_ -and "$($_)" -ne '' })
        if ($Items.Count -eq 0) { return '' }
        return [string]$Items[0]
    }

    return [string]$Name
}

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
    
    $Name = ConvertTo-CIPPOutboundSpamFilterName -Name $Name
    if ($null -ne $Name) {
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
    
    if ($null -ne $RecipientLimitExternalPerHour -and "$RecipientLimitExternalPerHour" -ne '') {
        $ParsedExternal = ConvertTo-CIPPOutboundSpamFilterInt -Value $RecipientLimitExternalPerHour
        if (-not $ParsedExternal.Ok) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitExternalPerHour must be an integer.' }
        }
        if ($ParsedExternal.Value -lt 0 -or $ParsedExternal.Value -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitExternalPerHour must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $RecipientLimitInternalPerHour -and "$RecipientLimitInternalPerHour" -ne '') {
        $ParsedInternal = ConvertTo-CIPPOutboundSpamFilterInt -Value $RecipientLimitInternalPerHour
        if (-not $ParsedInternal.Ok) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitInternalPerHour must be an integer.' }
        }
        if ($ParsedInternal.Value -lt 0 -or $ParsedInternal.Value -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitInternalPerHour must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $RecipientLimitPerDay -and "$RecipientLimitPerDay" -ne '') {
        $ParsedDay = ConvertTo-CIPPOutboundSpamFilterInt -Value $RecipientLimitPerDay
        if (-not $ParsedDay.Ok) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitPerDay must be an integer.' }
        }
        if ($ParsedDay.Value -lt 0 -or $ParsedDay.Value -gt 10000) {
            return [pscustomobject]@{ Ok = $false; Message = 'RecipientLimitPerDay must be between 0 and 10000.' }
        }
    }
    
    if ($null -ne $Priority -and "$Priority" -ne '') {
        $ParsedPriority = ConvertTo-CIPPOutboundSpamFilterInt -Value $Priority
        if (-not $ParsedPriority.Ok) {
            return [pscustomobject]@{ Ok = $false; Message = 'Priority must be an integer.' }
        }
        if ($ParsedPriority.Value -lt 0) {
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
    
    return [pscustomobject]@{ Ok = $true; Name = $Name }
}
