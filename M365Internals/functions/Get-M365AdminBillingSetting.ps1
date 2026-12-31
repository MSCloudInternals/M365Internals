function Get-M365AdminBillingSetting {
    <#
    .SYNOPSIS
        Retrieves a billing, licensing, or marketplace view from the Microsoft 365 admin center.

    .DESCRIPTION
        Reads one view per call. PurchaseServiceFieldLedFlag reads a capability flag.
        This command makes no purchases or changes to subscriptions.

        Each allotment view returns one page with its value array and any @odata.nextLink.
        Only CloudLicensingAllotments accepts a continuation.

    .PARAMETER NextLink
        Pass the previous CloudLicensingAllotments response's @odata.nextLink unchanged.
        Only the skip token is forwarded through the admin portal.

    .PARAMETER Name
        Selects BillingModel (the default), CloudLicensingAllotments, LicensedProductAllotments,
        LicenseRequestSummary, PurchaseServiceFieldLedFlag, or MarketplaceOfferRecommendation.

    .PARAMETER ProductId
        Unencoded licensed product identifier. Required only for LicensedProductAllotments.

    .PARAMETER AllotmentSourceOwnerType
        Optional owner type filter for LicensedProductAllotments.

    .PARAMETER AllotmentSourceState
        Optional state filter for LicensedProductAllotments.

    .PARAMETER AllotmentSourceType
        Optional source type filter for LicensedProductAllotments.

    .PARAMETER Force
        Bypasses the cached response for the selected view.

    .PARAMETER Raw
        Returns the original portal payload without the typed result metadata.

    .PARAMETER RawJson
        Returns the original payload as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminBillingSetting

        Retrieves the tenant billing model.

    .EXAMPLE
        Get-M365AdminBillingSetting -Name CloudLicensingAllotments

        Retrieves the first page of cloud licensing allotments with any continuation link.

    .EXAMPLE
        Get-M365AdminBillingSetting -Name LicensedProductAllotments -ProductId $productId

        Retrieves the first page of allotments for one licensed product.

    .EXAMPLE
        Get-M365AdminBillingSetting -Name MarketplaceOfferRecommendation -Raw

        Retrieves the original marketplace recommendation payload.

    .EXAMPLE
        Get-M365AdminBillingSetting -Name LicenseRequestSummary -Force -RawJson

        Retrieves a fresh license request summary as JSON.

    .OUTPUTS
        System.Object
        A typed result with the original payload in RawData. Raw returns the payload directly.

        System.String
        Formatted JSON when RawJson is specified.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Position = 0)]
        [ValidateSet('BillingModel', 'CloudLicensingAllotments', 'LicensedProductAllotments', 'LicenseRequestSummary',
            'PurchaseServiceFieldLedFlag', 'MarketplaceOfferRecommendation')]
        [string]$Name = 'BillingModel',

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson,

        [ValidateNotNullOrWhiteSpace()]
        [ValidateScript({ $_ -eq $_.Trim() -and $_ -notin '.', '..' -and $_ -notmatch '[/\\%?#\p{Cc}]' })]
        [string]$ProductId,

        [ValidateNotNullOrWhiteSpace()]
        [ValidatePattern('\A[^\p{Cc}]+\z')]
        [string]$AllotmentSourceOwnerType,

        [ValidateNotNullOrWhiteSpace()]
        [ValidatePattern('\A[^\p{Cc}]+\z')]
        [string]$AllotmentSourceState,

        [ValidateNotNullOrWhiteSpace()]
        [ValidatePattern('\A[^\p{Cc}]+\z')]
        [string]$AllotmentSourceType,

        [ValidateNotNullOrWhiteSpace()]
        [string]$NextLink
    )

    process {
        $views = @{
            BillingModel                   = '/admin/api/billing/BillingModel'
            CloudLicensingAllotments       = '/fd/MSGraph/beta/admin/cloudLicensing/allotments'
            LicensedProductAllotments      = '/fd/m365licensing/v3/licensedProducts/{0}/allotments'
            LicenseRequestSummary          = '/admin/api/licenses/requests/summary'
            PurchaseServiceFieldLedFlag    = '/fd/commerceapi/my-org/purchaseService.isFieldLedDeschutes'
            MarketplaceOfferRecommendation = '/admin/api/offerrec/marketplaceoffer'
        }
        $view = ($views.Keys -eq $Name)[0]
        $path = $views[$view]
        $cacheKey = "M365AdminBillingSetting:$view"

        if ($view -eq 'LicensedProductAllotments') {
            if (-not $ProductId) {
                throw 'ProductId is required for LicensedProductAllotments.'
            }

            $path = $path -f [uri]::EscapeDataString($ProductId)
            $query = @(
                if ($AllotmentSourceOwnerType) {
                    'allotmentSourceOwnerType={0}' -f [uri]::EscapeDataString($AllotmentSourceOwnerType)
                }
                if ($AllotmentSourceState) {
                    'allotmentSourceState={0}' -f [uri]::EscapeDataString($AllotmentSourceState)
                }
                if ($AllotmentSourceType) {
                    'allotmentSourceType={0}' -f [uri]::EscapeDataString($AllotmentSourceType)
                }
            )
            if ($query.Count) {
                $path += '?' + ($query -join '&')
            }
        }
        elseif ($ProductId -or $AllotmentSourceOwnerType -or $AllotmentSourceState -or $AllotmentSourceType) {
            throw 'ProductId and allotment source filters are supported only for LicensedProductAllotments.'
        }

        $endpoint = $path
        if ($NextLink) {
            if ($view -ne 'CloudLicensingAllotments' -or
                $NextLink -cnotmatch '\Ahttps://graph\.microsoft\.com/beta/admin/cloudLicensing/allotments(\?\$skiptoken=(?:[A-Za-z0-9._~+=/-]|%[0-9A-Fa-f]{2})+)\z') {
                throw 'NextLink must be a CloudLicensingAllotments Graph continuation with a single skip token.'
            }
            $path += $Matches[1]
        }
        if ($ProductId -or $NextLink) {
            # Keep case-sensitive identifiers and queries distinct in the case-insensitive cache.
            $pathBytes = [Text.Encoding]::UTF8.GetBytes($path)
            $cacheKey += ':' + [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($pathBytes))
        }

        $payload = Get-M365AdminPortalData -Path $path -Method Get -CacheKey $cacheKey -Force:$Force
        $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName "M365Admin.BillingSetting.$view" -Category 'Billing' -ItemName $view -Endpoint $endpoint
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
