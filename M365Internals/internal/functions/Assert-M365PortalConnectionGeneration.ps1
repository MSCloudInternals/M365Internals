function Assert-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Checks that the active portal connection has not been replaced since preflight.

    .DESCRIPTION
        Throws if the connection generation or the supplied tenant identifier has changed.

    .PARAMETER Generation
        Generation identifier captured during preflight.

    .PARAMETER TenantId
        Optional tenant identifier captured during preflight.

    .EXAMPLE
        Assert-M365PortalConnectionGeneration -Generation $sampleGeneration
    #>
    [CmdletBinding()]
    param (
        [guid]$Generation,

        [string]$TenantId
    )

    if (-not (Test-M365PortalConnectionGeneration @PSBoundParameters)) {
        throw 'The Microsoft 365 admin portal connection changed. Start a new invocation before updating settings.'
    }
}
