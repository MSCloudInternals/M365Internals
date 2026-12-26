function Assert-M365AdminSettingsReadback {
    <#
    .SYNOPSIS
        Stops a readback request when its effective session cannot be verified.

    .DESCRIPTION
        Marks the readback as skipped and throws if the request cannot be tied to the original write.

    .PARAMETER Context
        Readback state captured for the write.

    .PARAMETER Uri
        Optional request URI for tenant checks.

    .PARAMETER Headers
        Request headers to check for an explicit cookie override.

    .PARAMETER WebSession
        Request session to compare with the captured and current references.

    .EXAMPLE
        Assert-M365AdminSettingsReadback -Context $sampleContext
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
