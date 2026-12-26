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
            $selectors = @{}
            if ($name -eq 'MWSUsers') { $selectors.EntityName = 'Example' }
            $null = Get-M365AdminReportSetting -Name $name @selectors
        }
        Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $null -ne $Headers -and $Path -cnotin '/fd/msgraph/v1.0/users/$count', '/fd/msgraph/v1.0/devices/$count'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter {
            $Headers.Count -eq 1 -and $Headers.ConsistencyLevel -ceq 'eventual'
        }
    }

    It 'leaves unexpected count scalar <Scalar> unchanged' -ForEach @(
        @{ Scalar = '-2' }
        @{ Scalar = '2.5' }
        @{ Scalar = '1e3' }
        @{ Scalar = '9223372036854775808' }
        @{ Scalar = $false }
        @{ Scalar = 1.5 }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $Scalar }
        $typed = Get-M365AdminReportSetting -Name UserCount
        $typed.Value | Should -BeOfType ($Scalar.GetType())
        $typed.Value | Should -BeExactly $Scalar
        $typed.RawData | Should -BeExactly $Scalar
    }

    It 'encodes the MWS entity and preserves <Size> Output records in every view' -ForEach @(
        @{ Size = 0; Response = '{"Output":[]}' }
        @{ Size = 1; Response = '{"Output":[{"Label":"A"}]}' }
        @{ Size = 2; Response = '{"Output":[{},{}]}' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { ConvertFrom-Json -InputObject $Response }
        $query = @{ Name = 'MWSUsers'; EntityName = 'A B/C&x=1+%#?' }
        $expected = '/admin/api/reports/GetMWSUsers?entityname=A%20B%2FC%26x%3D1%2B%25%23%3F'
        $typed = Get-M365AdminReportSetting @query -Force
        $typed.PSObject.TypeNames | Should -Contain 'M365Admin.ReportSetting.MWSUsers'
        $typed.Endpoint | Should -BeExactly $expected
        $raw = Get-M365AdminReportSetting @query -Raw
        $json = Get-M365AdminReportSetting @query -RawJson | ConvertFrom-Json
        foreach ($payload in $typed, $typed.RawData, $raw, $json) {
            ($payload.Output -is [array]) | Should -BeTrue
            $payload.Output.Count | Should -Be $Size
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq $expected -and $PreserveJsonArray -and -not $Headers
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Force -and $CacheKey -clike 'M365AdminReportSetting:MWSUsers:*'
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
        { Get-M365AdminReportSetting -Name UserCount -Limit 1 } | Should -Throw
        { Get-M365AdminReportSetting -Name DeviceCount -Limit 1 } | Should -Throw
        { Get-M365AdminReportSetting -Name MWSUsers -EntityName A -Limit 1 } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'rejects missing, blank or misplaced entities before any request' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {}
        { Get-M365AdminReportSetting -Name MWSUsers } | Should -Throw '*EntityName*'
        { Get-M365AdminReportSetting -Name MWSUsers -EntityName $null } | Should -Throw
        { Get-M365AdminReportSetting -Name MWSUsers -EntityName '' } | Should -Throw
        { Get-M365AdminReportSetting -Name MWSUsers -EntityName '   ' } | Should -Throw
        foreach ($view in 'AdoptionScore', 'AdminDashboardPreferences', 'OverviewMetrics', 'UserCount', 'DeviceCount') {
            { Get-M365AdminReportSetting -Name $view -EntityName A } | Should -Throw '*EntityName*'
        }
        Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }
}

InModuleScope M365Internals {
    Describe 'Get-M365AdminReportSetting transport and cache' {
        BeforeEach {
            $previous = @{}
            $previous.Session = $script:m365PortalSession
            $previous.Headers = $script:m365PortalHeaders
            $previous.Cache = $script:m365CacheStore
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{ 'X-Test' = 'base' }
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
        }

        AfterEach {
            $script:m365PortalSession = $previous.Session
            $script:m365PortalHeaders = $previous.Headers
            $script:m365CacheStore = $previous.Cache
        }

        It 'sends only the literal aggregate GET for <Report> and caches the original scalar' -ForEach @(
            @{ Report = 'UserCount'; Route = '/fd/msgraph/v1.0/users/$count'; Text = '004294967296'; Total = 4294967296L }
            @{ Report = 'DeviceCount'; Route = '/fd/msgraph/v1.0/devices/$count'; Text = '0'; Total = 0L }
        ) {
            Mock Invoke-WebRequest {
                [pscustomobject]@{ StatusCode = 200; Headers = @{ 'Content-Type' = 'text/plain' }; Content = $Text }
            }
            $typed = Get-M365AdminReportSetting -Name $Report
            $typed.PSObject.TypeNames | Should -Contain "M365Admin.ReportSetting.$Report"
            $typed.Endpoint | Should -BeExactly $Route
            $typed.Value | Should -BeOfType ([long])
            $typed.Value | Should -Be $Total
            $typed.RawData | Should -BeOfType ([string])
            $typed.RawData | Should -BeExactly $Text
            $raw = Get-M365AdminReportSetting -Name $Report -Raw
            $raw | Should -BeOfType ([string])
            $raw | Should -BeExactly $Text
            Get-M365AdminReportSetting -Name $Report -RawJson | Should -BeExactly ('"' + $Text + '"')
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $null = Get-M365AdminReportSetting -Name $Report -Force
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter {
                $Uri.OriginalString -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and
                -not $Body -and $Headers.ConsistencyLevel -ceq 'eventual' -and $Headers['X-Test'] -ceq 'base'
            }
        }

        It 'keeps numeric JSON counts numeric and caches each total separately' {
            Mock Invoke-WebRequest {
                $content = if ($Uri.AbsolutePath -ceq '/fd/msgraph/v1.0/users/$count') { '5' } else { '0' }
                [pscustomobject]@{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $content }
            }
            (Get-M365AdminReportSetting -Name UserCount).Value | Should -Be 5
            (Get-M365AdminReportSetting -Name DeviceCount).Value | Should -Be 0
            Get-M365AdminReportSetting -Name DeviceCount -Raw | Should -BeOfType ([long])
            Get-M365AdminReportSetting -Name UserCount -RawJson | Should -BeExactly '5'
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'does not turn a singleton JSON array into a scalar count' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = '["7"]' }
            }
            $typed = Get-M365AdminReportSetting -Name DeviceCount
            ($typed.RawData -is [array]) | Should -BeTrue
            $typed.RawData[0] | Should -BeExactly '7'
            $typed.PSObject.Properties.Name | Should -Not -Contain 'Value'
        }

        It 'isolates MWS entity casing and preserves top-level arrays through the cache' {
            Mock Invoke-WebRequest {
                $content = if ($Uri.Query -ceq '?entityname=Example') { '[]' } else { '[{}]' }
                [pscustomobject]@{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $content }
            }
            $first = Get-M365AdminReportSetting -Name MWSUsers -EntityName Example
            $second = Get-M365AdminReportSetting -Name MWSUsers -EntityName example
            ($first.RawData -is [array]) | Should -BeTrue
            $first.RawData.Count | Should -Be 0
            ($second.RawData -is [array]) | Should -BeTrue
            $second.RawData.Count | Should -Be 1
            Get-M365AdminReportSetting -Name MWSUsers -EntityName Example -RawJson | Should -BeExactly '[]'
            $cached = Get-M365AdminReportSetting -Name MWSUsers -EntityName example -RawJson | ConvertFrom-Json -NoEnumerate
            ($cached -is [array]) | Should -BeTrue
            $cached.Count | Should -Be 1
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }
    }
}
