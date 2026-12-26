Describe 'Get-M365AdminSearchAndIntelligenceSetting' {
    BeforeEach {
        $requests = [System.Collections.Generic.List[object]]::new()
        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{ Profile = $Context } }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $requests.Add($PesterBoundParameters)
            if ($CacheKey -eq 'M365AdminService:SearchIntelligenceAnalytics') {
                return [pscustomobject]@{ Marker = $requests.Count; Rows = @([pscustomobject]@{ Total = 42 }) }
            }
            [pscustomobject]@{ Marker = $requests.Count }
        }
    }

    It 'keeps <Section> typed and ordered across default, raw and JSON views' -ForEach @(
        @{ Section = 'Overview'; Count = 2; Fields = 'SearchIntelligenceHomeCards', 'UsageAnalytics' }
        @{ Section = 'Insights'; Count = 4; Fields = 'UsageAnalytics', 'Reports', 'AdoptionScore' }
        @{ Section = 'Answers'; Count = 6; Fields = 'ModernResultTypes', 'News', 'Pivots', 'Qnas' }
        @{ Section = 'DataSources'; Count = 1; Fields = 'UdtConnectorsSummary' }
        @{ Section = 'Customizations'; Count = 2; Fields = 'ConfigurationSettings', 'FirstRunExperience' }
        @{ Section = 'Configurations'; Count = 1; Fields = 'Marker' }
    ) {
        $expectedType = if ($Section -eq 'Configurations') { 'M365Admin.SearchSetting.Configurations' } else { "M365Admin.SearchAndIntelligenceSetting.$Section" }
        $typed = Get-M365AdminSearchAndIntelligenceSetting -Name $Section.ToLowerInvariant()
        $requests.Count | Should -Be $Count
        $typed.PSObject.TypeNames[0] | Should -BeExactly $expectedType
        $typed.PSObject.Properties.Name | Should -BeExactly $Fields
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 0 -ParameterFilter { $Force }
        $requests.Clear()
        $raw = Get-M365AdminSearchAndIntelligenceSetting -Name $Section -Raw -Force
        $requests.Count | Should -Be $Count
        $raw.PSObject.TypeNames[0] | Should -BeExactly $expectedType
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times $Count -ParameterFilter { $Force }
        $requests.Clear()
        $json = Get-M365AdminSearchAndIntelligenceSetting -Name $Section -RawJson
        $requests.Count | Should -Be $Count
        $json | Should -BeExactly (ConvertTo-Json -InputObject $typed -Depth 30)
        $json | Should -BeExactly (ConvertTo-Json -InputObject $raw -Depth 30)
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times $Count -ParameterFilter { $Force }
    }

    It 'reads each of the twelve settings once in grouped All with Force=<Refresh>' -ForEach @(
        @{ Refresh = $false }
        @{ Refresh = $true }
    ) {
        $reads = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName M365Internals Get-M365AdminSearchSetting { $reads.Add($Name); $Name }
        Mock -ModuleName M365Internals Get-M365AdminReportSetting { $reads.Add($Name); $Name }
        Mock -ModuleName M365Internals Get-M365AdminService { $reads.Add($Name); $Name }

        $null = Get-M365AdminSearchAndIntelligenceSetting -Name All -Force:$Refresh

        $reads | Should -BeExactly @(
            'SearchIntelligenceHomeCards', 'SearchAndIntelligenceUsageAnalytics', 'Reports', 'AdoptionScore'
            'ModernResultTypes', 'News', 'Pivots', 'Qnas', 'UdtConnectorsSummary'
            'ConfigurationSettings', 'FirstRunExperience', 'Configurations'
        )
    }

    It 'reads analytics once and isolates the two grouped results with Force=<Refresh>' -ForEach @(
        @{ Refresh = $false }
        @{ Refresh = $true }
    ) {
        $typeName = 'M365Admin.SearchAndIntelligenceSetting'
        $sections = [ordered]@{
            Overview       = 'SearchIntelligenceHomeCards', 'UsageAnalytics'
            Insights       = 'UsageAnalytics', 'Reports', 'AdoptionScore'
            Answers        = 'ModernResultTypes', 'News', 'Pivots', 'Qnas'
            DataSources    = 'UdtConnectorsSummary'
            Customizations = 'ConfigurationSettings', 'FirstRunExperience'
            Configurations = 'Marker'
        }
        $result = Get-M365AdminSearchAndIntelligenceSetting -Force:$Refresh
        $result.PSObject.TypeNames[0] | Should -BeExactly $typeName
        $result.PSObject.Properties.Name | Should -BeExactly @($sections.Keys)
        foreach ($section in $sections.Keys) {
            $result.$section.PSObject.Properties.Name | Should -BeExactly $sections[$section]
            if ($section -ne 'Configurations') {
                $result.$section.PSObject.TypeNames[0] | Should -BeExactly "$typeName.$section"
            }
        }
        $result.Configurations.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.SearchSetting.Configurations'
        $overview = $result.Overview.UsageAnalytics
        $insights = $result.Insights.UsageAnalytics
        foreach ($analytics in $overview, $insights) {
            $analytics.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Service.SearchIntelligenceAnalytics'
            $analytics.RawData.Marker | Should -Be 2
            $analytics.Rows | Should -HaveCount 1
        }
        $overview.Marker = 99
        $overview.RawData.Rows[0].Total = 0
        $insights.Marker | Should -Be 2
        $insights.RawData.Rows[0].Total | Should -Be 42
        $insights.Rows[0].Total = 7
        $overview.Rows[0].Total | Should -Be 0
        $requests.Count | Should -Be 15
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 15 -ParameterFilter { [bool]$Force -eq $Refresh }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $CacheKey -ceq 'M365AdminService:SearchIntelligenceAnalytics'
        }
    }

    It 'retries analytics in Insights when the service returns an unavailable result for Overview' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $requests.Add($PesterBoundParameters)
            if ($requests.Count -eq 2) { throw 'synthetic outage' }
            [pscustomobject]@{ Marker = $requests.Count }
        } -ParameterFilter { $CacheKey -eq 'M365AdminService:SearchIntelligenceAnalytics' }
        $result = Get-M365AdminSearchAndIntelligenceSetting -Force
        $result.Overview.SearchIntelligenceHomeCards.Marker | Should -Be 1
        $result.Overview.UsageAnalytics.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Insights.UsageAnalytics.RawData.Marker | Should -Be 3
        $result.Configurations.Marker | Should -Be 16
        $requests.Count | Should -Be 16
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 2 -ParameterFilter {
            $Force -and $CacheKey -ceq 'M365AdminService:SearchIntelligenceAnalytics'
        }
    }

    It 'recovers in Insights when the first service getter throws under strict mode' {
        $attempts = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName M365Internals Get-M365AdminService {
            $attempts.Add($Name)
            if ($attempts.Count -eq 1) { throw 'synthetic failure' }
            [pscustomobject]@{ Marker = 'retry' }
        }
        $result = & (Get-Module M365Internals) {
            Set-StrictMode -Version Latest
            Get-M365AdminSearchAndIntelligenceSetting -ErrorAction Stop
        }
        $result.Overview.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Overview.Name | Should -BeExactly 'Overview'
        $result.Insights.UsageAnalytics.Marker | Should -BeExactly 'retry'
        $attempts | Should -BeExactly @('SearchAndIntelligenceUsageAnalytics', 'SearchAndIntelligenceUsageAnalytics')
    }

    It 'keeps a single-item array from a leaf intact in every composition' {
        Mock -ModuleName M365Internals Get-M365AdminSearchSetting { ,@('sample') }
        $section = Get-M365AdminSearchAndIntelligenceSetting -Name DataSources
        $grouped = Get-M365AdminSearchAndIntelligenceSetting
        $flat = Get-M365AdminSearchAndIntelligenceSetting -Raw
        foreach ($payload in $section, $grouped.DataSources, $flat) {
            ($payload.UdtConnectorsSummary -is [array]) | Should -BeTrue
            $payload.UdtConnectorsSummary | Should -HaveCount 1
            $payload.UdtConnectorsSummary[0] | Should -BeExactly 'sample'
        }
    }

    It 'flattens All once per leaf and retains the default service and report payloads' {
        $raw = Get-M365AdminSearchAndIntelligenceSetting -Name All -Raw
        $raw.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.SearchAndIntelligenceSetting.Raw'
        $raw.PSObject.Properties.Name | Should -BeExactly @(
            'SearchIntelligenceHomeCards', 'UsageAnalytics', 'Reports', 'AdoptionScore'
            'ModernResultTypes', 'News', 'Pivots', 'Qnas', 'UdtConnectorsSummary'
            'ConfigurationSettings', 'FirstRunExperience', 'Configurations'
        )
        $raw.UsageAnalytics.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Service.SearchIntelligenceAnalytics'
        $raw.UsageAnalytics.RawData.Marker | Should -Be 2
        $raw.Reports.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.ReportSetting.Reports'
        $raw.Reports.RawData.Marker | Should -Be 3
        $raw.AdoptionScore.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.ReportSetting.AdoptionScore'
        $raw.Configurations.Marker | Should -Be 15
        $requests.Count | Should -Be 15
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 15 -ParameterFilter { -not $Force }

        # Qnas includes a body-dependent hash in the cache key.
        $requests[10].CacheKey | Should -Match '^M365AdminSearchSetting:Qnas:[0-9A-F]{64}$'
        $requests.CacheKey | Should -BeExactly @(
            'M365AdminSearchSetting:SearchIntelligenceHomeCards'
            'M365AdminService:SearchIntelligenceAnalytics'
            'M365AdminReportSetting:Reports'
            'M365AdminReportSetting:ProductivityScoreConfig'
            'M365AdminReportSetting:ProductivityScoreCustomerOption'
            'M365AdminSearchSetting:ModernResultTypes'
            'M365AdminSearchSetting:NewsOptions'
            'M365AdminSearchSetting:NewsIndustry'
            'M365AdminSearchSetting:NewsMsbEnabled'
            'M365AdminSearchSetting:Pivots'
            $requests[10].CacheKey
            'M365AdminSearchSetting:UdtConnectorsSummary'
            'M365AdminSearchSetting:ConfigurationSettings'
            'M365AdminSearchSetting:FirstRunExperience'
            'M365AdminSearchSetting:Configurations'
        )
        $requests.Path | Should -BeExactly @(
            '/admin/api/searchadminapi/searchintelligencehome/cards'
            '/admin/api/services/apps/searchintelligenceanalytics'
            '/admin/api/reports/config/GetTenantConfiguration'
            '/admin/api/reports/productivityScoreConfig/GetProductivityScoreConfig'
            '/admin/api/reports/productivityScoreCustomerOption'
            '/admin/api/searchadminapi/modernResultTypes'
            '/admin/api/searchadminapi/news/options/Bing'
            '/admin/api/searchadminapi/news/industry/Bing'
            '/admin/api/searchadminapi/news/msbenabled/Bing'
            '/admin/api/searchadminapi/Pivots'
            '/admin/api/searchadminapi/Qnas'
            '/admin/api/searchadminapi/UDTConnectorsSummary'
            '/admin/api/searchadminapi/ConfigurationSettings'
            '/admin/api/searchadminapi/firstrunexperience/get'
            '/admin/api/searchadminapi/configurations'
        )
        $requests.Clear()
        $json = Get-M365AdminSearchAndIntelligenceSetting -RawJson -Force
        $json | Should -BeExactly (ConvertTo-Json -InputObject $raw -Depth 30)
        $requests.Count | Should -Be 15
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 15 -ParameterFilter { $Force }
    }

    It 'calls the default leaf views with Force and gives RawJson precedence over Raw' {
        Mock -ModuleName M365Internals Get-M365AdminSearchSetting { $Name }
        Mock -ModuleName M365Internals Get-M365AdminReportSetting { $Name }
        Mock -ModuleName M365Internals Get-M365AdminService { $Name }

        $json = Get-M365AdminSearchAndIntelligenceSetting -Raw -RawJson -Force
        $json | Should -BeOfType [string]
        $flat = $json | ConvertFrom-Json
        $flat.UsageAnalytics | Should -BeExactly 'SearchAndIntelligenceUsageAnalytics'
        foreach ($field in $flat.PSObject.Properties.Name -ne 'UsageAnalytics') {
            $flat.$field | Should -BeExactly $field
        }
        $defaultView = { $Force -and -not $Raw -and -not $RawJson }
        Should -Invoke Get-M365AdminSearchSetting -ModuleName M365Internals -Exactly -Times 9 -ParameterFilter $defaultView
        Should -Invoke Get-M365AdminReportSetting -ModuleName M365Internals -Exactly -Times 2 -ParameterFilter $defaultView
        Should -Invoke Get-M365AdminService -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter $defaultView
    }

    It 'isolates a failed section only in grouped All and continues with later sections' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { throw 'synthetic failure' } -ParameterFilter {
            $CacheKey -eq 'M365AdminSearchSetting:ModernResultTypes'
        }
        $result = Get-M365AdminSearchAndIntelligenceSetting
        $result.Answers.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Answers.Name | Should -BeExactly 'Answers'
        $result.Answers.Reason | Should -BeExactly 'TenantSpecific'
        $result.DataSources.UdtConnectorsSummary.Marker | Should -Be 6
        $result.Configurations.Marker | Should -Be 9
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 10
        { Get-M365AdminSearchAndIntelligenceSetting -Name Answers } | Should -Throw '*synthetic failure*'
        { Get-M365AdminSearchAndIntelligenceSetting -Raw } | Should -Throw '*synthetic failure*'
        { Get-M365AdminSearchAndIntelligenceSetting -RawJson } | Should -Throw '*synthetic failure*'
    }

    It 'protects standalone Configurations but lets a thrown leaf error escape raw All' {
        Mock -ModuleName M365Internals Get-M365AdminSearchSetting { [pscustomobject]@{ Marker = $Name } }
        Mock -ModuleName M365Internals Get-M365AdminSearchSetting { throw 'synthetic failure' } -ParameterFilter {
            $Name -eq 'Configurations'
        }
        $result = Get-M365AdminSearchAndIntelligenceSetting -Name configurations -Raw
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Name | Should -BeExactly 'Configurations'
        $result.Reason | Should -BeExactly 'TenantSpecific'
        (Get-M365AdminSearchAndIntelligenceSetting).Configurations.Name | Should -BeExactly 'Configurations'
        { Get-M365AdminSearchAndIntelligenceSetting -Raw } | Should -Throw '*synthetic failure*'
    }
}
