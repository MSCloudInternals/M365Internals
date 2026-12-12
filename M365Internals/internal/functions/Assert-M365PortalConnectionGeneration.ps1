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

    if ($Generation -ne ([guid]$script:m365PortalConnectionGeneration) -or
        ($PSBoundParameters.ContainsKey('TenantId') -and $TenantId -ne $script:m365PortalConnection.TenantId)) {
        throw 'The Microsoft 365 admin portal connection changed. Start a new invocation before updating settings.'
    }
}
