function Get-M365AdminTenantSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center tenant settings.

    .DESCRIPTION
        Reads tenant-level configuration and status payloads from the admin center tenant endpoints.

    .PARAMETER Name
        The tenant settings payload to retrieve. AdminDashboardTenantSettings returns
        tenant-wide dashboard and marketplace flags. HasObjectsWithDirSyncErrors reports
        whether any objects have directory sync errors. DirectorySyncManagement returns
        directory sync status and support links. UnifiedStorageQuotaEligibility reports
        eligibility and over-quota status for unified SharePoint and OneDrive storage.
        ReportsPrivacyEnabled returns the reporting privacy flag. Its default and raw output
        preserves unexpected arrays so callers can validate the Boolean response.
        AccountSkus adds M365Admin.TenantSetting.AccountSkus to each object by default.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw tenant settings payload. AccountSkus streams array rows.

    .PARAMETER RawJson
        Returns the raw tenant settings payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminTenantSetting -Name AccountSkus

        Retrieves the tenant SKU inventory payload.

    .EXAMPLE
        Get-M365AdminTenantSetting -Name HasObjectsWithDirSyncErrors -Force

        Checks for directory sync errors without using the cache. The Value property
        contains the Boolean result. Use -Raw to return the Boolean directly.

    .EXAMPLE
        Get-M365AdminTenantSetting -Name DirectorySyncManagement -RawJson

        Returns the directory sync management payload as JSON.

    .OUTPUTS
        Object
        Returns the selected tenant settings payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('AADLink', 'AccountSkus', 'AdminDashboardTenantSettings', 'DataLocationAndCommitments',
            'DirectorySyncManagement', 'EligibleToRemoveSac', 'HasObjectsWithDirSyncErrors', 'LocalDataLocation',
            'O365ActivationUserCounts', 'ReportsPrivacyEnabled', 'UnifiedStorageQuotaEligibility')]
        [string]$Name,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $path = switch ($Name) {
            'AADLink' { '/admin/api/tenant/AADLink' }
            'AccountSkus' { '/admin/api/tenant/accountSkus' }
            'AdminDashboardTenantSettings' { '/admin/api/admindashboard/tenantsettings' }
            'DataLocationAndCommitments' { '/admin/api/tenant/datalocationandcommitments' }
            'DirectorySyncManagement' { '/admin/api/DirsyncManagement/manage' }
            'EligibleToRemoveSac' { '/admin/api/tenant/isTenantEligibleToRemoveSAC' }
            'HasObjectsWithDirSyncErrors' { '/admin/api/DirsyncManagement/hasobjectswithdirsyncerrors' }
            'LocalDataLocation' { '/admin/api/tenant/localdatalocation' }
            'O365ActivationUserCounts' { '/admin/api/tenant/o365activationusercounts' }
            'ReportsPrivacyEnabled' { '/admin/api/tenant/isReportsPrivacyEnabled' }
            'UnifiedStorageQuotaEligibility' { '/_api/v2.1/unifiedStorageQuotaEligible' }
        }

        if ($Name -eq 'AccountSkus') {
            $skus = Get-M365AdminTenantAccountSkus -Path $path -Force:$Force -Raw:($Raw -or $RawJson)
            return Resolve-M365AdminOutput -DefaultValue $skus -Raw:$Raw -RawJson:$RawJson
        }

        $typedNames = 'AdminDashboardTenantSettings', 'DirectorySyncManagement',
            'HasObjectsWithDirSyncErrors', 'UnifiedStorageQuotaEligibility'
        $useTypedResult = $Name -in $typedNames
        $itemName = if ($useTypedResult) { ($typedNames -eq $Name)[0] } else { $Name }
        $request = @{
            CacheKey          = "M365AdminTenantSetting:$itemName"
            Force             = $Force
            PreserveJsonArray = $useTypedResult -or $Name -eq 'ReportsPrivacyEnabled'
        }
        if ($Name -in 'DataLocationAndCommitments', 'LocalDataLocation') {
            $request.Headers = Get-M365PortalContextHeaders -Context DataLocation
        }
        elseif ($Name -eq 'AdminDashboardTenantSettings') {
            $request.Headers = Get-M365PortalContextHeaders -Context Homepage
        }

        $rawResult = Get-M365AdminPortalData -Path $path -Method Get @request
        $typeName = "M365Admin.TenantSetting.$itemName"
        if ($Name -eq 'ReportsPrivacyEnabled' -and $null -eq $rawResult) {
            return $null
        }
        # Keep a malformed array distinct from a scalar Boolean for strict consumers.
        if ($Name -eq 'ReportsPrivacyEnabled' -and $rawResult -is [array]) {
            if (-not $RawJson) {
                $PSCmdlet.WriteObject($rawResult, $false)
                return
            }
            return Resolve-M365AdminOutput -DefaultValue $rawResult -RawJson:$RawJson
        }
        if (-not $useTypedResult) {
            $result = Add-M365TypeName -InputObject $rawResult -TypeName $typeName
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        if ($Raw -and -not $RawJson -and $rawResult -is [array]) {
            $PSCmdlet.WriteObject($rawResult, $false)
            return
        }
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName $typeName -Category 'Tenant settings' -ItemName $itemName -Endpoint $path
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}