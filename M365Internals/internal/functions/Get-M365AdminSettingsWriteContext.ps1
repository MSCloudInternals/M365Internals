function Get-M365AdminSettingsWriteContext {
    <#
    .SYNOPSIS
        Captures the portal identity before resolving tenant paths or reading settings.

    .DESCRIPTION
        Returns the connection generation and tenant identifier in a hashtable.
        Throws if either is missing.

    .EXAMPLE
        $context = Get-M365AdminSettingsWriteContext
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param ()

    # Refresh can rebuild the connection object without replacing the session.
    $context = @{
        Generation = $script:m365PortalConnectionGeneration
        TenantId   = $script:m365PortalConnection.TenantId
    }
    if (-not $context.Generation -or [string]::IsNullOrWhiteSpace($context.TenantId)) {
        throw 'No active Microsoft 365 admin portal tenant is available. Run Connect-M365Portal first.'
    }
    return $context
}
