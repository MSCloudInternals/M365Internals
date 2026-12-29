function Get-M365PortalConnectionStatus {
    <#
    .SYNOPSIS
        Reports local Microsoft 365 portal connection availability.

    .DESCRIPTION
        Reports whether a connection exists in this PowerShell session and whether it
        retains a dedicated browser profile. This is local state, not a live authentication
        check or verification of an account or tenant.

    .EXAMPLE
        Get-M365PortalConnectionStatus

        Reports the local connection and browser-profile availability.

    .OUTPUTS
        M365Portal.ConnectionStatus
        Local connection and retained browser-profile flags.
    #>
    [CmdletBinding()]
    [OutputType('M365Portal.ConnectionStatus', [pscustomobject])]
    param()

    $present = $null -ne $script:m365PortalSession -and $null -ne $script:m365PortalConnection
    $profilePath = $script:m365PortalRetainedProfilePath
    [pscustomobject]@{
        PSTypeName = 'M365Portal.ConnectionStatus'
        ConnectionPresent = $present
        RetainedBrowserProfile = $present -and
            -not [string]::IsNullOrWhiteSpace($profilePath) -and
            ([System.IO.Directory]::Exists($profilePath))
    }
}
