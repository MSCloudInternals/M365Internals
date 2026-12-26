function Get-M365AdminHomeData {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center home page data.

    .DESCRIPTION
        Reads the ClassicModernAdminDataStream payload used by the admin center home page.
        This endpoint requires the x-adminapp-request header observed in the portal HAR.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw home page data payload.

    .PARAMETER RawJson
        Returns the raw home page data payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminHomeData

        Retrieves the admin center home page data stream.

    .OUTPUTS
        Object
        Returns the parsed home page data payload.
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
