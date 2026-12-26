function Get-M365AdminReportSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center report settings, dashboard preferences, and usage data.

    .DESCRIPTION
        Reads tenant reporting configuration, the current administrator's dashboard preferences,
        overview metrics, usage reports, or tenant counts. Inactive usage fields are returned
        as supplied by the portal.

        UserCount and DeviceCount request unfiltered totals with eventual consistency and
        do not list identities. The typed Value converts nonnegative integer text to Int64
        when in range. RawData, Raw and RawJson retain the original scalar type.

    .PARAMETER Name
        The payload to retrieve. Defaults to TenantConfiguration. Use AdminDashboardPreferences
        for personal dashboard settings, OverviewMetrics for the overview, or InactiveUsersOneDriveUsage,
        InactiveUsersOneDriveUsageVSB (legacy view), or InactiveUsersTeamsUsage for inactive usage.
        Select UserCount or DeviceCount for a total, or MWSUsers for a report entity's users.

    .PARAMETER Limit
        Maximum number of records to request for OverviewMetrics. Supply a positive integer
        or omit this parameter to leave the limit to the service.

    .PARAMETER EntityName
        Required only for MWSUsers. Supply the nonblank report entity name without URL encoding.
        The cache distinguishes entity names that differ only in case.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw payload for the selected section.

    .PARAMETER RawJson
        Returns the raw payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminReportSetting -Name TenantConfiguration

        Retrieves the tenant reporting configuration payload.

    .EXAMPLE
        Get-M365AdminReportSetting -Name AdminDashboardPreferences

        Retrieves dashboard preferences for the current administrator.

    .EXAMPLE
        Get-M365AdminReportSetting -Name OverviewMetrics -Limit 10

        Requests up to ten overview metrics and retains the Output array.

    .EXAMPLE
        Get-M365AdminReportSetting -Name UserCount

        Retrieves the tenant user count. Use DeviceCount for the device count.

    .EXAMPLE
        Get-M365AdminReportSetting -Name MWSUsers -EntityName $reportEntity

        Retrieves the users report for the specified entity and retains its Output array.

    .OUTPUTS
        Object
        Returns the selected report payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('AdoptionScore', 'ProductivityScoreConfig', 'ProductivityScoreCustomerOption', 'Reports', 'TenantConfiguration',
            'AdminDashboardPreferences', 'OverviewMetrics', 'InactiveUsersOneDriveUsage', 'InactiveUsersOneDriveUsageVSB', 'InactiveUsersTeamsUsage',
            'UserCount', 'DeviceCount', 'MWSUsers')]
        [string]$Name = 'TenantConfiguration',

        [Parameter()]
        [ValidateRange('Positive')]
        [int]$Limit,

        [Parameter()]
        [ValidateNotNullOrWhiteSpace()]
        [string]$EntityName,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        if ($PSBoundParameters.ContainsKey('Limit') -and $Name -ne 'OverviewMetrics') {
            throw 'Limit is only supported with -Name OverviewMetrics.'
        }
        if ($Name -eq 'MWSUsers' -and -not $PSBoundParameters.ContainsKey('EntityName')) {
            throw 'EntityName is required with -Name MWSUsers.'
        }
        if ($Name -ne 'MWSUsers' -and $PSBoundParameters.ContainsKey('EntityName')) {
            throw 'EntityName is only supported with -Name MWSUsers.'
        }

        if ($Name -eq 'AdoptionScore') {
            $productivityScoreConfig = Get-M365AdminPortalData -Path '/admin/api/reports/productivityScoreConfig/GetProductivityScoreConfig' -CacheKey 'M365AdminReportSetting:ProductivityScoreConfig' -Force:$Force
            $productivityScoreCustomerOption = Get-M365AdminPortalData -Path '/admin/api/reports/productivityScoreCustomerOption' -CacheKey 'M365AdminReportSetting:ProductivityScoreCustomerOption' -Force:$Force

            $result = [pscustomobject]@{
                ProductivityScoreConfig         = $productivityScoreConfig
                ProductivityScoreCustomerOption = $productivityScoreCustomerOption
            }

            $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.ReportSetting.AdoptionScore'
            $rawResult = [pscustomobject]@{
                ProductivityScoreConfig         = $productivityScoreConfig
                ProductivityScoreCustomerOption = $productivityScoreCustomerOption
            }

            return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
        }

        $path = switch ($Name) {
            'TenantConfiguration' { '/admin/api/reports/config/GetTenantConfiguration' }
            'ProductivityScoreConfig' { '/admin/api/reports/productivityScoreConfig/GetProductivityScoreConfig' }
            'ProductivityScoreCustomerOption' { '/admin/api/reports/productivityScoreCustomerOption' }
            'Reports' { '/admin/api/reports/config/GetTenantConfiguration' }
            'AdminDashboardPreferences' { '/admin/api/admindashboard/preferences' }
            'OverviewMetrics' { '/admin/api/metrics/GetOverviewMetrics' }
            'InactiveUsersOneDriveUsage' { '/admin/api/products/inactiveUsers/OneDriveUsage' }
            'InactiveUsersOneDriveUsageVSB' { '/admin/api/products/inactiveUsers/OneDriveUsageVSB' }
            'InactiveUsersTeamsUsage' { '/admin/api/products/inactiveUsers/TeamsUsage' }
            'UserCount' { '/fd/msgraph/v1.0/users/$count' }
            'DeviceCount' { '/fd/msgraph/v1.0/devices/$count' }
            'MWSUsers' { '/admin/api/reports/GetMWSUsers' }
        }

        $cacheKey = "M365AdminReportSetting:$Name"
        if ($PSBoundParameters.ContainsKey('Limit')) {
            $path += "?limit=$Limit"
            $cacheKey += ":limit=$Limit"
        }
        if ($Name -eq 'MWSUsers') {
            $path += '?entityname=' + [uri]::EscapeDataString($EntityName)
            # The portal cache compares keys case-insensitively.
            $cacheKey += ':entityname=' + [Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($EntityName))
        }

        $isCount = $Name -in 'UserCount', 'DeviceCount'
        $request = @{
            CacheKey          = $cacheKey
            Force             = $Force
            PreserveJsonArray = $Name -like 'InactiveUsers*' -or $Name -eq 'MWSUsers' -or $isCount
        }
        if ($Name -eq 'AdminDashboardPreferences') {
            $request.Headers = Get-M365PortalContextHeaders -Context Homepage
        }
        elseif ($isCount) {
            $request.Headers = @{ ConsistencyLevel = 'eventual' }
        }

        $rawResult = Get-M365AdminPortalData -Path $path -Method Get @request
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.ReportSetting.{0}" -f $Name) -Category 'Reports' -ItemName $Name -Endpoint $path
        if ($isCount -and $rawResult -is [string] -and $rawResult -match '^\s*[0-9]+\s*$') {
            $parsedCount = 0L
            if ([long]::TryParse($rawResult, [ref]$parsedCount)) {
                $result.Value = $parsedCount
            }
        }
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}
