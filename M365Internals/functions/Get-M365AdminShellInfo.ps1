function Get-M365AdminShellInfo {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center shell information.

    .DESCRIPTION
        Reads the coordinated bootstrap shell information payload used by the admin center shell.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw shell information payload.

    .PARAMETER RawJson
        Returns the raw shell information payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminShellInfo

        Retrieves the admin center shell information payload.

    .EXAMPLE
        Get-M365AdminShellInfo -Force

        Retrieves fresh shell information without using cache.

    .OUTPUTS
        Object
        Returns the shell information payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    begin {
        Update-M365PortalConnectionSettings
    }

    process {
        $metadata = @{
            ItemName = 'ShellInfo'
            Label    = 'shell info'
            Endpoint = '/admin/api/coordinatedbootstrap/shellinfo'
            CacheKey = 'ShellInfo'
            Minutes  = 15
        }
        Get-M365AdminPlatformMetadataResult @metadata -Force:$Force -Raw:$Raw -RawJson:$RawJson
    }
}
