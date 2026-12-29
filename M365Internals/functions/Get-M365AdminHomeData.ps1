function Get-M365AdminHomeData {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center home page data.

    .DESCRIPTION
        Reads the ClassicModernAdminDataStream for the admin center home page.
        By default, returns one typed wrapper with ItemName, Category, Endpoint and
        the original payload in RawData. Array elements are also available in Items.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the unwrapped payload, emitting array elements individually.

    .PARAMETER RawJson
        Returns the payload as formatted JSON, preserving arrays. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminHomeData

        Retrieves home page data with platform metadata.

    .OUTPUTS
        M365Admin.HomeData
        The default wrapper includes platform metadata and RawData.

        System.Object
        Raw returns the original payload, emitting array elements individually.

        System.String
        RawJson serializes the payload and takes precedence over Raw.
    #>
    [CmdletBinding()]
    [OutputType('M365Admin.HomeData', [object], [string])]
    param (
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $endpoint = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'
        $request = @{
            Path          = $endpoint
            Headers       = Get-M365PortalContextHeaders -Context Homepage
            CacheKey      = 'M365AdminHomeData'
            CacheMinutes  = 5
            FailurePrefix = 'Failed to retrieve M365 admin home data:'
        }
        $payload = Get-M365AdminPortalData @request -Force:$Force -PreserveJsonArray
        $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName 'M365Admin.HomeData' -Category 'Platform metadata' -ItemName 'HomeData' -Endpoint $endpoint
        Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
