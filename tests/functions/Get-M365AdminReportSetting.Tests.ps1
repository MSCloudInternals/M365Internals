Describe 'Get-M365AdminReportSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{ 'X-Test-Profile' = $Context } }
    }

    It 'keeps the default tenant configuration distinct from personal dashboard preferences' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ DismissPersonalizationCallout = 0; CopilotQuickstartGuideBannerDismissed = $false }
        }

        (Get-M365AdminReportSetting).ItemName | Should -BeExactly 'TenantConfiguration'
        $result = Get-M365AdminReportSetting -Name AdminDashboardPreferences -Force
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.ReportSetting.AdminDashboardPreferences'
        $result.DismissPersonalizationCallout | Should -BeExactly 0
        $result.CopilotQuickstartGuideBannerDismissed | Should -BeFalse
        $raw = Get-M365AdminReportSetting -Name AdminDashboardPreferences -Raw
        $json = Get-M365AdminReportSetting -Name AdminDashboardPreferences -RawJson | ConvertFrom-Json
        foreach ($payload in $result.RawData, $raw, $json) {
            $payload.PSObject.Properties.Name | Should -Be @('DismissPersonalizationCallout', 'CopilotQuickstartGuideBannerDismissed')
        }
        Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Context -ceq 'Homepage'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/admindashboard/preferences' -and $Headers['X-Test-Profile'] -ceq 'Homepage'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/reports/config/GetTenantConfiguration' -and
            $CacheKey -ceq 'M365AdminReportSetting:TenantConfiguration' -and -not $Force
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq '/admin/api/admindashboard/preferences' -and
            $CacheKey -ceq 'M365AdminReportSetting:AdminDashboardPreferences' -and $Force
        }
    }

    It 'does not request or pass context headers for other report views' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{} }
        $attributes = (Get-Command Get-M365AdminReportSetting).Parameters['Name'].Attributes
        $names = ($attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }).ValidValues
        $otherViews = $names -ne 'AdminDashboardPreferences'
        $otherViews | Should -Contain 'TenantConfiguration'
        foreach ($name in $otherViews) {
            $null = Get-M365AdminReportSetting -Name $name
        }
        Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $null -ne $Headers
        }
    }

    It 'reads <Report> without assuming any inactive usage fields' -ForEach @(
        @{ Report = 'InactiveUsersOneDriveUsage'; Route = 'OneDriveUsage' }
        @{ Report = 'InactiveUsersOneDriveUsageVSB'; Route = 'OneDriveUsageVSB' }
        @{ Report = 'InactiveUsersTeamsUsage'; Route = 'TeamsUsage' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{} }
        $result = Get-M365AdminReportSetting -Name $Report -Force
        $result.PSObject.TypeNames | Should -Contain "M365Admin.ReportSetting.$Report"
        $result.Endpoint | Should -BeExactly "/admin/api/products/inactiveUsers/$Route"
        $result.PSObject.Properties.Name | Should -Be @('ItemName', 'Category', 'Endpoint', 'RawData')
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq "/admin/api/products/inactiveUsers/$Route" -and
            $CacheKey -ceq "M365AdminReportSetting:$Report" -and $Force -and $PreserveJsonArray
        }
    }

    It 'preserves a <Size>-item array if an inactive usage read returns one' -ForEach @(
        @{ Size = 0; Response = '[]' }
        @{ Size = 1; Response = '[{}]' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { ConvertFrom-Json -InputObject $Response -NoEnumerate }
        $typed = Get-M365AdminReportSetting -Name InactiveUsersTeamsUsage
        $json = Get-M365AdminReportSetting -Name InactiveUsersTeamsUsage -RawJson
        ($typed.RawData -is [array]) | Should -BeTrue
        $typed.RawData.Count | Should -Be $Size
        ($json | ConvertFrom-Json -NoEnumerate) -is [array] | Should -BeTrue
        @(Get-M365AdminReportSetting -Name InactiveUsersTeamsUsage -Raw).Count | Should -Be $Size
    }

    It 'preserves <Size> overview records in the Output array in every view' -ForEach @(
        @{ Size = 0; Response = '{"Output":[]}' }
        @{ Size = 1; Response = '{"Output":[{}]}' }
        @{ Size = 2; Response = '{"Output":[{},{}]}' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { ConvertFrom-Json -InputObject $Response }
        $typed = Get-M365AdminReportSetting -Name OverviewMetrics
        $typed.PSObject.TypeNames | Should -Contain 'M365Admin.ReportSetting.OverviewMetrics'
        $raw = Get-M365AdminReportSetting -Name OverviewMetrics -Raw
        $json = Get-M365AdminReportSetting -Name OverviewMetrics -RawJson | ConvertFrom-Json
        foreach ($payload in $typed, $typed.RawData, $raw, $json) {
            ($payload.Output -is [array]) | Should -BeTrue
            $payload.Output.Count | Should -Be $Size
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq '/admin/api/metrics/GetOverviewMetrics' -and
            $CacheKey -ceq 'M365AdminReportSetting:OverviewMetrics' -and -not $Force
        }
    }

    It 'includes overview limit <_> in both the request and cache key' -ForEach @(1, 25) {
        $requested = $_
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{ Output = @() } }
        $result = Get-M365AdminReportSetting -Name OverviewMetrics -Limit $requested -Force
        $result.Endpoint | Should -BeExactly "/admin/api/metrics/GetOverviewMetrics?limit=$requested"
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq "/admin/api/metrics/GetOverviewMetrics?limit=$requested" -and
            $CacheKey -ceq "M365AdminReportSetting:OverviewMetrics:limit=$requested" -and $Force
        }
    }

    It 'rejects invalid or misplaced limits before making any requests' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {}
        { Get-M365AdminReportSetting -Limit 1 } | Should -Throw
        { Get-M365AdminReportSetting -Name AdoptionScore -Limit 1 } | Should -Throw
        { Get-M365AdminReportSetting -Name OverviewMetrics -Limit 0 } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }
}
