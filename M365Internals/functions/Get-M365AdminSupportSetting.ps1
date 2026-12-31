function Get-M365AdminSupportSetting {
    <#
    .SYNOPSIS
        Retrieves one Microsoft 365 admin center support setting.

    .DESCRIPTION
        Reads the support widget configuration, a user-specific support flag, or the
        available support providers. Each call selects one view. It opens no tickets.

    .PARAMETER Name
        Selects the support view. FeatureSettings is the default.

    .PARAMETER Force
        Refreshes only the selected view.

    .PARAMETER Raw
        Returns the original boolean or object.

    .PARAMETER RawJson
        Returns the original payload as JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminSupportSetting -Name SupportVendors

        Retrieves direct and partner support information.

    .EXAMPLE
        Get-M365AdminSupportSetting -Name IsInfrequentUser -Raw

        Returns the portal's boolean value.

    .OUTPUTS
        Object
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Position = 0)]
        [ValidateSet('DefaultMinimizeSupportWidget', 'FeatureSettings', 'LazyLoadingConfig',
            'IsInfrequentUser', 'IsMCBubbleEnable', 'ShowGuidedSupportJourney', 'SupportVendors')]
        [string]$Name = 'FeatureSettings',

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $views = @{
            DefaultMinimizeSupportWidget = '/api/concierge/DefaultMinimizeSupportWidget'
            FeatureSettings              = '/api/concierge/FeatureSettings'
            LazyLoadingConfig            = '/api/concierge/GetLazyLodingConfig'
            IsInfrequentUser             = '/api/concierge/IsInfrequentUser'
            IsMCBubbleEnable             = '/api/concierge/IsMCBubbleEnable'
            ShowGuidedSupportJourney     = '/api/concierge/ShowGuidedSupportJourney'
            SupportVendors               = '/api/tenantauthorization/SupportVendors'
        }
        $view = ($views.Keys -eq $Name)[0]
        $path = $views[$view]
        $payload = Get-M365AdminPortalData -Path $path -Method Get -CacheKey "M365AdminSupportSetting:$view" -Headers (Get-M365PortalContextHeaders -Context Homepage) -Force:$Force
        $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName "M365Admin.SupportSetting.$view" -Category 'Support' -ItemName $view -Endpoint $path
        Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
