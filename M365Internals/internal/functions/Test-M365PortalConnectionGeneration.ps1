function Test-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Tests whether the active portal connection still matches a captured identity.

    .DESCRIPTION
        Returns true when the captured identity still matches
        and any supplied request paths pass the tenant checks.

    .PARAMETER Generation
        Captured connection generation identifier.

    .PARAMETER TenantId
        Expected tenant identifier, if supplied.

    .PARAMETER RequestPath
        Optional relative paths to check for tenant conflicts.

    .EXAMPLE
        Test-M365PortalConnectionGeneration -Generation $sampleGeneration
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
