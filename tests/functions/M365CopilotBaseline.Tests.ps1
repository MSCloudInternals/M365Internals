InModuleScope M365Internals {
    Describe 'Purview baseline in both public Copilot views' {
        BeforeEach {
            $tenant = '11111111-1111-1111-1111-111111111111'
            $otherTenant = '22222222-2222-2222-2222-222222222222'
            $script:m365PortalConnection = @{ TenantId = $tenant }
            $script:m365PortalConnectionGeneration = [guid]::NewGuid()
            $overviewKey = 'M365AdminCopilotOverview:AIBaselineSummary'
            $settingKey = 'M365AdminCopilotSetting:AIBaselineSummary'
            $baselineUri = 'https://admin.cloud.microsoft/fd/purview/apiproxy/cpm/v1.0/Tenant/AIBaselineSummary'
            $requests = [Collections.Generic.List[object]]::new()
            $state = @{ Fail = $false; Reconnect = $false }
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ Section = ([uri]$Uri).AbsolutePath }
            }
            Mock Invoke-M365PortalRequest -ParameterFilter { $Uri -eq $baselineUri } {
                $requests.Add(@{ Method = $Method; Headers = $Headers.Clone() })
                if ($state.Reconnect) { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
                if ($state.Fail) { throw 'HTTP 403 unexpected fixture detail' }
                [pscustomobject]@{ Attempt = $requests.Count; Items = @('single') }
            }
        }

        AfterEach { Disconnect-M365Portal }

        It 'keeps cold, warm and forced responses in separate tenant keys' {
            $overview = Get-M365AdminCopilotOverview Security
            $setting = Get-M365AdminCopilotSetting Optimize
            $overview.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotOverview.Security'
            $setting.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotSetting.Optimize'
            $overview.AIBaselineSummary.Attempt | Should -Be 1
            $setting.AIBaselineSummary.Attempt | Should -Be 2
            (Get-M365AdminCopilotOverview Security -Raw).AIBaselineSummary.Attempt | Should -Be 1
            (Get-M365AdminCopilotSetting AIBaselineSummary -RawJson | ConvertFrom-Json).Attempt | Should -Be 2
            $requests | Should -HaveCount 2

            (Get-M365AdminCopilotOverview Security -Force).AIBaselineSummary.Attempt | Should -Be 3
            (Get-M365Cache -CacheKey $settingKey -TenantId $tenant).Value.Attempt | Should -Be 2
            $leaf = Get-M365AdminCopilotSetting AIBaselineSummary -Force -RawJson | ConvertFrom-Json
            $leaf.Attempt | Should -Be 4
            ($leaf.Items -is [array]) | Should -BeTrue
            $leaf.Items | Should -HaveCount 1
            (Get-M365Cache -CacheKey $overviewKey -TenantId $tenant).Value.Attempt | Should -Be 3
            (Get-M365Cache -CacheKey $settingKey -TenantId $tenant).Value.Attempt | Should -Be 4

            $requests | Should -HaveCount 4
            $requestIds = foreach ($request in $requests) {
                $request.Method | Should -BeExactly 'Get'
                $headers = $request.Headers
                $headers.Count | Should -Be 8
                $headers.tenantid | Should -BeExactly $tenant
                $headers.'x-tid' | Should -BeExactly $tenant
                $headers.'client-type' | Should -BeExactly 'purview'
                $headers.'x-clientpage' | Should -BeExactly '/'
                $headers.'client-version' | Should -BeExactly '1.0.2774.1'
                $headers.'x-tabvisible' | Should -BeExactly 'visible'
                $headers.'x-clientpkgversion' | Should -BeExactly ''
                [guid]::Parse($headers.'client-request-id')
            }
            @($requestIds | Sort-Object -Unique) | Should -HaveCount 4
        }

        It 'keeps <View> failure and invalidation local to that view' -ForEach @(
            @{ View = 'Overview'; Read = { (Get-M365AdminCopilotOverview Security -Force).AIBaselineSummary }; Reason = 'TenantSpecific' }
            @{ View = 'Setting'; Read = { (Get-M365AdminCopilotSetting Optimize -Force).AIBaselineSummary }; Reason = 'AccessDenied' }
        ) {
            $null = Get-M365AdminCopilotOverview Security
            $null = Get-M365AdminCopilotSetting Optimize
            $state.Fail = $true

            $failure = & $Read
            $failure.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
            $failure.Name | Should -BeExactly 'AIBaselineSummary'
            $failure.Reason | Should -BeExactly $Reason
            $failure.Error | Should -BeExactly 'HTTP 403 (Forbidden).'
            $failedKey = if ($View -eq 'Overview') { $overviewKey } else { $settingKey }
            Get-M365Cache -CacheKey $failedKey | Should -BeNullOrEmpty
            if ($View -eq 'Overview') {
                (Get-M365AdminCopilotSetting Optimize).AIBaselineSummary.Attempt | Should -Be 2
            }
            else {
                (Get-M365AdminCopilotOverview Security).AIBaselineSummary.Attempt | Should -Be 1
            }
            $requests | Should -HaveCount 3
        }

        It 'propagates a reconnect at the <View> baseline without publishing or continuing' -ForEach @(
            @{ View = 'Overview'; Read = { Get-M365AdminCopilotOverview Security -Force }; Dispatches = 4 }
            @{ View = 'Setting'; Read = { Get-M365AdminCopilotSetting Optimize -Force }; Dispatches = 7 }
        ) {
            $state.Reconnect = $true
            { & $Read } | Should -Throw -ErrorId M365CacheReadConnectionChanged
            Should -Invoke Invoke-M365PortalRequest -Times $Dispatches -Exactly
            Get-M365Cache -CacheKey $overviewKey | Should -BeNullOrEmpty
            Get-M365Cache -CacheKey $settingKey | Should -BeNullOrEmpty
        }

        It 'uses the tenant captured by each public invocation before its baseline callback' {
            Mock Get-M365AdminPortalData {
                if ($Path -like '*/getNexusBootInfo') { $script:m365PortalConnection.TenantId = $otherTenant }
                if ($Headers) { [pscustomobject]@{ Tenant = $Headers.tenantid; Tid = $Headers.'x-tid' } }
            }

            $overview = Get-M365AdminCopilotOverview Security
            $setting = Get-M365AdminCopilotSetting Optimize
            $overview.AIBaselineSummary.Tenant | Should -BeExactly $tenant
            $overview.AIBaselineSummary.Tid | Should -BeExactly $tenant
            $setting.AIBaselineSummary.Tenant | Should -BeExactly $otherTenant
            $setting.AIBaselineSummary.Tid | Should -BeExactly $otherTenant
        }
    }
}
