function Test-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Tests whether the active portal connection still matches a captured identity.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [guid]$Generation,

        [string]$TenantId,

        [string[]]$RequestPath
    )

    if ($Generation -ne ([guid]$script:m365PortalConnectionGeneration) -or
        ($PSBoundParameters.ContainsKey('TenantId') -and $TenantId -ne $script:m365PortalConnection.TenantId)) {
        return $false
    }

    foreach ($path in $RequestPath) {
        if (-not $script:m365PortalSession -or
            (Test-M365PortalRequestTenantConflict -CookieContainer $script:m365PortalSession.Cookies -Uri "https://admin.cloud.microsoft$path" -TenantId $TenantId)) {
            return $false
        }
    }

    return $true
}
