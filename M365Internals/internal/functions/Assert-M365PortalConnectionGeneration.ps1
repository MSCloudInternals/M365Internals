function Assert-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Checks that the active portal connection has not been replaced since preflight.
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
