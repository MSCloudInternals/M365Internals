function Test-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Tests whether the active portal connection still matches a captured identity.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [guid]$Generation,

        [string]$TenantId
    )

    return $Generation -eq ([guid]$script:m365PortalConnectionGeneration) -and
        (-not $PSBoundParameters.ContainsKey('TenantId') -or $TenantId -eq $script:m365PortalConnection.TenantId)
}
