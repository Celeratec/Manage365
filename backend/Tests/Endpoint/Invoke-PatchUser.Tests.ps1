BeforeAll {
    class HttpResponseContext {
        [int]$StatusCode
        [object]$Body
    }
    $accelerators = [PowerShell].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not ([System.Management.Automation.PSTypeName]'HttpStatusCode').Type) {
        $accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode])
    }
    function Assert-CIPPJITCredentialWriteAllowed { param($Headers, $Action) }
    function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev) }
    function New-GraphBulkRequest { param($tenantid, $Requests) }
    function Get-CippException { param($Exception) @{ NormalizedError = "$Exception" } }
    . "$PSScriptRoot/../../Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions/Identity/Administration/Users/Invoke-PatchUser.ps1"
}

Describe 'Invoke-PatchUser JIT credential-write refusal' {
    BeforeEach {
        Mock Assert-CIPPJITCredentialWriteAllowed { throw 'Password change is not permitted for callers restricted by a JIT Role Template.' }
        Mock New-GraphBulkRequest { }
        Mock Write-LogMessage { }
    }

    It 'refuses a <Shape> body that carries <Property>' -ForEach @(
        @{ Shape = 'Hashtable'; Property = 'passwordProfile' }
        @{ Shape = 'Hashtable'; Property = 'passwordPolicies' }
        @{ Shape = 'PSCustomObject'; Property = 'passwordProfile' }
    ) {
        $User = @{ id = '11111111-1111-1111-1111-111111111111'; tenantFilter = 'contoso.com'; $Property = @{ password = 'x' } }
        $Body = if ($Shape -eq 'Hashtable') { $User } else { [pscustomobject]$User }
        $Response = Invoke-PatchUser -Request @{ Params = @{ CIPPEndpoint = 'PatchUser' }; Headers = @{ 'x-ms-client-principal' = 'e30=' }; Body = $Body }
        $Response.StatusCode | Should -Be 403
        Should -Invoke Assert-CIPPJITCredentialWriteAllowed -Times 1 -Exactly
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'refuses a Hashtable body in an array of users' {
        $Body = @(
            @{ id = '11111111-1111-1111-1111-111111111111'; tenantFilter = 'contoso.com'; jobTitle = 'Engineer' }
            @{ id = '22222222-2222-2222-2222-222222222222'; tenantFilter = 'contoso.com'; passwordProfile = @{ password = 'x' } }
        )
        $Response = Invoke-PatchUser -Request @{ Params = @{ CIPPEndpoint = 'PatchUser' }; Headers = @{ 'x-ms-client-principal' = 'e30=' }; Body = $Body }
        $Response.StatusCode | Should -Be 403
        Should -Invoke New-GraphBulkRequest -Times 0
    }

    It 'does not consult the credential gate for a non-credential patch' {
        $Body = [pscustomobject]@{ id = '11111111-1111-1111-1111-111111111111'; tenantFilter = 'contoso.com'; jobTitle = 'Engineer' }
        $null = Invoke-PatchUser -Request @{ Params = @{ CIPPEndpoint = 'PatchUser' }; Headers = @{ 'x-ms-client-principal' = 'e30=' }; Body = $Body }
        Should -Invoke Assert-CIPPJITCredentialWriteAllowed -Times 0
    }
}
