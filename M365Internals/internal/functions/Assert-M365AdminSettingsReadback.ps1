function Assert-M365AdminSettingsReadback {
    <#
    .SYNOPSIS
        Stops a readback request when its effective session cannot be verified.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [hashtable]$Context,

        [uri]$Uri,

        [hashtable]$Headers,

        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession = $script:m365PortalSession
    )

    if ($Context.Skipped -or -not $WebSession -or
        -not [object]::ReferenceEquals($WebSession, $Context.WebSession) -or
        -not [object]::ReferenceEquals($WebSession, $script:m365PortalSession) -or
        -not (Test-M365PortalConnectionGeneration -Generation $Context.Generation -TenantId $Context.TenantId) -or
        ($Headers -and $Headers.PSBase.Keys -contains 'Cookie') -or $WebSession.Headers.PSBase.Keys -contains 'Cookie' -or
        ($Uri -and (Test-M365PortalRequestTenantConflict -CookieContainer $WebSession.Cookies -Uri $Uri -TenantId $Context.TenantId))) {
        $Context.Skipped = $true
        throw 'Settings readback skipped because the effective Microsoft 365 admin portal connection could not be verified.'
    }
}
