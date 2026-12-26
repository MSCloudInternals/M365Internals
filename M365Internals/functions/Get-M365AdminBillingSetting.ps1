function Get-M365AdminBillingSetting {
    <#
    .SYNOPSIS
        Retrieves a billing, licensing, or marketplace view from the Microsoft 365 admin center.

    .DESCRIPTION
        Reads one view per call. PurchaseServiceFieldLedFlag reads a capability flag.
        This command makes no purchases or changes to subscriptions.

        CloudLicensingAllotments returns only the first page. The response retains
        the value array and any @odata.nextLink. The command does not follow that link.

    .PARAMETER Name
        Selects BillingModel (the default), CloudLicensingAllotments, LicenseRequestSummary,
        PurchaseServiceFieldLedFlag, or MarketplaceOfferRecommendation.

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
    [CmdletBinding()]
    param (
        [ValidateSet('BillingModel', 'CloudLicensingAllotments', 'LicenseRequestSummary',
            'PurchaseServiceFieldLedFlag', 'MarketplaceOfferRecommendation')]
        [string]$Name = 'BillingModel',

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $views = @{
            BillingModel                   = '/admin/api/billing/BillingModel'
            CloudLicensingAllotments       = '/fd/MSGraph/beta/admin/cloudLicensing/allotments'
            LicenseRequestSummary          = '/admin/api/licenses/requests/summary'
            PurchaseServiceFieldLedFlag    = '/fd/commerceapi/my-org/purchaseService.isFieldLedDeschutes'
            MarketplaceOfferRecommendation = '/admin/api/offerrec/marketplaceoffer'
        }
        $view = ($views.Keys -eq $Name)[0]
        $path = $views[$view]
        $cacheKey = "M365AdminBillingSetting:$view"

        $payload = Get-M365AdminPortalData -Path $path -Method Get -CacheKey $cacheKey -Force:$Force
        $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName "M365Admin.BillingSetting.$view" -Category 'Billing' -ItemName $view -Endpoint $path
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
