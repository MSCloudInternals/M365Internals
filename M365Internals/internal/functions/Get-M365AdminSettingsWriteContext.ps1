function Get-M365AdminSettingsWriteContext {
    <#
    .SYNOPSIS
        Captures the portal identity before resolving tenant paths or reading settings.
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
