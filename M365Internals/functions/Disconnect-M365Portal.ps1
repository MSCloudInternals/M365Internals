function Disconnect-M365Portal {
    <#
    .SYNOPSIS
        Releases the local Microsoft 365 portal connection.

    .DESCRIPTION
        Releases the module's in-memory portal session, headers, and connection metadata,
        clears the portal cache for all tenants, and invalidates the active connection
        generation. You can run this command even when no connection is active.

        Disconnecting leaves browser profiles and caller-supplied web sessions intact.
        It does not sign out of Microsoft 365 or revoke credentials. Run Connect-M365Portal
        to establish another module connection.

    .EXAMPLE
        Disconnect-M365Portal

        Releases the local portal connection and clears cached portal data.

    .OUTPUTS
        None.
    #>
    [CmdletBinding()]
    param()

    $script:m365PortalConnectionGeneration = [guid]::Empty
    $script:m365PortalSession = $null
    $script:m365PortalHeaders = $null
    $script:m365PortalAccountHint = $null
    $script:m365PortalConnection = $null
    $script:m365PortalRetainedProfilePath = $null
    Clear-M365Cache -All
    $script:m365CacheNextPruneAt = $null
}
