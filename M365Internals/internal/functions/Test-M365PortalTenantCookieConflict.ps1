function Test-M365PortalTenantCookieConflict {
    <#
    .SYNOPSIS
        Tests whether a portal tenant cookie identifies a different tenant.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [Parameter(Mandatory)]
        [System.Net.Cookie]$Cookie,

        [Parameter(Mandatory)]
        [string]$TenantId
    )

    # Sessions identified by bootstrap can have an opaque tenant cookie.
    $cookieTenant = [guid]::Empty
    return $Cookie.Name -eq 's.UserTenantId' -and
        [guid]::TryParseExact(($Cookie.Value -replace '^"([^"]*)"$', '$1'), 'D', [ref]$cookieTenant) -and
        $cookieTenant -ne [guid]::Empty -and
        $cookieTenant.ToString('D') -ne $TenantId
}
