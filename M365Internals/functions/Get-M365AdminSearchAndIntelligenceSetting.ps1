function Get-M365AdminSearchAndIntelligenceSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Search & intelligence data.

    .DESCRIPTION
        By default, reads twelve distinct settings and groups them by landing-page section.
        Insights receives an independent copy of the usage analytics from Overview.
        If that read fails or returns an unavailable result, Insights tries again.
        If a section throws, grouped All returns an unavailable result for that section
        and continues with the remaining sections.
        A named section propagates errors except for Configurations, which returns
        the search result directly or an unavailable result if the read throws.

    .PARAMETER Name
        Selects Overview, Insights, Answers, DataSources, Customizations, or Configurations.
        The default is All.

    .PARAMETER Force
        Bypasses the cache for every underlying read. A successful usage analytics
        read is still shared within a single All request.

    .PARAMETER Raw
        For All, returns a flat object containing each underlying getter's default result
        once. Errors thrown by those getters propagate. A named section keeps its usual shape.

    .PARAMETER RawJson
        Serializes the Raw view as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminSearchAndIntelligenceSetting

        Retrieves the primary Search & intelligence landing-page sections.

    .EXAMPLE
        Get-M365AdminSearchAndIntelligenceSetting -Raw

        Returns the flat bundle with a single UsageAnalytics result.

    .EXAMPLE
        Get-M365AdminSearchAndIntelligenceSetting -Name Insights -Force -RawJson

        Refreshes usage analytics, reports, and adoption score and returns the section as JSON.

    .OUTPUTS
        System.Object
        The grouped sections, flat bundle, or selected section.

        System.String
        The formatted JSON returned by RawJson.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('All', 'Answers', 'Configurations', 'Customizations', 'DataSources', 'Insights', 'Overview')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $sections = [ordered]@{
            Overview       = 'SearchIntelligenceHomeCards', 'UsageAnalytics'
            Insights       = 'UsageAnalytics', 'Reports', 'AdoptionScore'
            Answers        = 'ModernResultTypes', 'News', 'Pivots', 'Qnas'
            DataSources    = 'UdtConnectorsSummary'
            Customizations = 'ConfigurationSettings', 'FirstRunExperience'
            Configurations = 'Configurations'
        }

        $typeName = 'M365Admin.SearchAndIntelligenceSetting'
        $flat = $Name -eq 'All' -and ($Raw -or $RawJson)
        $overviewAnalytics = $null
        $result = [ordered]@{}
        foreach ($section in $sections.Keys) {
            if ($Name -ne 'All' -and $Name -ne $section) { continue }

            # Flat All collects each field once, in first occurrence order.
            $fields = if ($flat) { $result } else { [ordered]@{} }
            try {
                foreach ($field in $sections[$section]) {
                    if ($fields.Contains($field)) { continue }

                    if ($field -eq 'UsageAnalytics') {
                        if ($null -ne $overviewAnalytics) {
                            $fields[$field] = Copy-M365CacheValue -Value $overviewAnalytics
                        }
                        else {
                            $fields[$field] = Get-M365AdminService -Name SearchAndIntelligenceUsageAnalytics -Force:$Force
                        }
                    }
                    elseif ($field -in 'Reports', 'AdoptionScore') {
                        $fields[$field] = Get-M365AdminReportSetting -Name $field -Force:$Force
                    }
                    else {
                        $fields[$field] = Get-M365AdminSearchSetting -Name $field -Force:$Force
                    }
                }

                if ($flat) { continue }

                if ($section -eq 'Configurations') {
                    $value = $fields.Configurations
                }
                else {
                    $value = Add-M365TypeName -InputObject ([pscustomobject]$fields) -TypeName "$typeName.$section"
                }

                if ($section -eq 'Overview' -and $null -ne $value.UsageAnalytics -and
                    $value.UsageAnalytics.PSObject.TypeNames -notcontains 'M365Admin.UnavailableResult') {
                    $overviewAnalytics = $value.UsageAnalytics
                }
            }
            catch {
                if ($_.FullyQualifiedErrorId -eq 'M365CacheReadConnectionChanged') { throw }
                if ($flat -or ($Name -ne 'All' -and $section -ne 'Configurations')) { throw }

                $value = New-M365AdminUnavailableResult -Name $section -Description 'The Search & intelligence section did not return a usable payload.' -Reason 'TenantSpecific' -ErrorMessage $_.Exception.Message
            }

            if ($Name -ne 'All') {
                return Resolve-M365AdminOutput -DefaultValue $value -Raw:$Raw -RawJson:$RawJson
            }
            $result[$section] = $value
        }

        if ($flat) {
            $payload = Add-M365TypeName -InputObject ([pscustomobject]$result) -TypeName "$typeName.Raw"
            return Resolve-M365AdminOutput -RawValue $payload -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ([pscustomobject]$result) -TypeName $typeName
    }
}
