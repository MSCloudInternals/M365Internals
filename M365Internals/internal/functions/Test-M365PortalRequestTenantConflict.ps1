function Test-M365PortalRequestTenantConflict {
    <#
    .SYNOPSIS
        Tests for a conflicting tenant cookie in the effective scope of a portal request.

    .DESCRIPTION
        Returns true if any cookie applicable to the request identifies a different tenant.

    .PARAMETER CookieContainer
        Collection to check for applicable cookies.

    .PARAMETER Uri
        Request URI that determines which cookies apply.

    .PARAMETER TenantId
        Expected tenant identifier.

    .EXAMPLE
        Test-M365PortalRequestTenantConflict -CookieContainer $sampleCookies -Uri $sampleUri -TenantId $sampleTenantId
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
