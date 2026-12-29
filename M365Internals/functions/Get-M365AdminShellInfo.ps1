function Get-M365AdminShellInfo {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center shell information.

    .DESCRIPTION
        Reads shell information from the admin center coordinated bootstrap endpoint.
        By default, returns one typed wrapper with ItemName, Category, Endpoint and
        the original payload in RawData. Array elements are also available in Items.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the unwrapped payload, emitting array elements individually.

    .PARAMETER RawJson
        Returns the payload as formatted JSON, preserving arrays. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminShellInfo

        Retrieves shell information with platform metadata.

    .EXAMPLE
        Get-M365AdminShellInfo -Force

        Retrieves fresh shell information without using cache.

    .OUTPUTS
        M365Admin.ShellInfo
        The default wrapper includes platform metadata and RawData.

        System.Object
        Raw returns the original payload, emitting array elements individually.

        System.String
        RawJson serializes the payload and takes precedence over Raw.
    #>
    [CmdletBinding()]
    [OutputType('M365Admin.ShellInfo', [object], [string])]
    param (
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $endpoint = '/admin/api/coordinatedbootstrap/shellinfo'
        $request = @{
            Path          = $endpoint
            Headers       = Get-M365PortalContextHeaders -Context Homepage
            CacheKey      = 'ShellInfo'
            CacheMinutes  = 15
            FailurePrefix = 'Failed to retrieve M365 admin shell info:'
        }
        $payload = Get-M365AdminPortalData @request -Force:$Force -PreserveJsonArray
        $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName 'M365Admin.ShellInfo' -Category 'Platform metadata' -ItemName 'ShellInfo' -Endpoint $endpoint
        Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
