function Test-M365PortalRequestTenantConflict {
    <#
    .SYNOPSIS
        Tests for a conflicting tenant cookie in the effective scope of a portal request.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [Parameter(Mandatory)]
        [System.Net.CookieContainer]$CookieContainer,

        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter(Mandatory)]
        [string]$TenantId
    )

    foreach ($cookie in $CookieContainer.GetCookies($Uri)) {
        if (Test-M365PortalTenantCookieConflict -Cookie $cookie -TenantId $TenantId) {
            return $true
        }
    }

    return $false
}
