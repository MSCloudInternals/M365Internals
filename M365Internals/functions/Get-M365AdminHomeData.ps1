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
        -Raw emits the payload and -RawJson returns JSON as a System.String.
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
            ItemName = 'HomeData'
            Label    = 'home data'
            Endpoint = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'
            CacheKey = 'M365AdminHomeData'
            Minutes  = 5
        }
        Get-M365AdminPlatformMetadataResult @metadata -Force:$Force -Raw:$Raw -RawJson:$RawJson
    }
}
