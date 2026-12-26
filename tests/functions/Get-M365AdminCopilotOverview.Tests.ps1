Describe 'Get-M365AdminCopilotOverview' {
    BeforeEach {
        InModuleScope M365Internals {
            $script:previousCopilotTestCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
        }

        $requests = [System.Collections.Generic.List[object]]::new()
        $snapshot = [ref]0

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'offline-copilot-tenant' }
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $requests.Add([pscustomobject]@{
                Uri = $Uri
                Method = $Method
                Headers = $Headers
            })
            $snapshot.Value++
            [pscustomobject]@{ Snapshot = $snapshot.Value; Uri = $Uri }
        }
    }

    AfterEach {
        InModuleScope M365Internals {
            $script:m365CacheStore = $script:previousCopilotTestCache
            Remove-Variable previousCopilotTestCache -Scope Script
        }
    }

    It 'issues 35 distinct GETs <Mode> and zero on a warm default repeat' -ForEach @(
        @{ Mode = 'by default with an empty cache'; Prewarm = $false; Options = @{} }
        @{ Mode = 'with -Force over a warm cache'; Prewarm = $true; Options = @{ Force = $true } }
    ) {
        if ($Prewarm) {
            $previous = Get-M365AdminCopilotOverview
            $requests.Clear()
        }

        $result = Get-M365AdminCopilotOverview @Options
        $requests.Count | Should -Be 35
        @($requests | Where-Object Method -CNE 'Get').Count | Should -Be 0
        @($requests | Group-Object Uri -CaseSensitive | Where-Object Count -gt 1).Count | Should -Be 0
        foreach ($path in '/admin/api/settings/company/copilotpolicy/pin',
            '/admin/api/Copilot/getcopilotlicenseassignmentdate', '/fd/MSGraph/v1.0/subscribedSkus') {
            $shared = @($requests | Where-Object Uri -CEQ "https://admin.cloud.microsoft$path")
            $shared.Count | Should -Be 1
            $shared[0].Headers | Should -BeNullOrEmpty
        }

        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotOverview'
        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly 'Overview,Security,Usage,About'
        foreach ($name in $result.PSObject.Properties.Name) {
            $result.$name.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.CopilotOverview.$name"
        }
        # Similarly named metrics come from different report endpoints.
        foreach ($metric in 'AdoptionByProducts', 'AdoptionByDate', 'CopilotChatAdoptionByPeriod', 'CopilotChatAdoptionByDate') {
            $result.Overview.$metric.Uri | Should -Match '/GetReportData\?entityName='
            $result.Usage.$metric.Uri | Should -Match '/GetSummaryDataV3\?.*&active_view='
        }
        $result.Usage.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $result.About.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $result.Usage.LicenseAssignmentDate.Snapshot | Should -Be $result.Overview.LicenseAssignmentDate.Snapshot
        $result.About.LicenseAssignmentDate.Snapshot | Should -Be $result.Overview.LicenseAssignmentDate.Snapshot
        $result.About.SubscribedSkus.Snapshot | Should -Be $result.Overview.SubscribedSkus.Snapshot
        if ($Prewarm) {
            $result.Overview.PinPolicy.Snapshot | Should -Not -Be $previous.Overview.PinPolicy.Snapshot
        }

        $requests.Clear()
        $warm = Get-M365AdminCopilotOverview
        $requests.Count | Should -Be 0
        $warm.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotOverview'
        ($warm | ConvertTo-Json -Depth 30) | Should -BeExactly ($result | ConvertTo-Json -Depth 30)
        $raw = Get-M365AdminCopilotOverview -Name aLl -Raw
        $raw.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotOverview'
        Get-M365AdminCopilotOverview -RawJson | Should -BeExactly ($result | ConvertTo-Json -Depth 30)
        Get-M365AdminCopilotOverview -Name aBoUt -RawJson | Should -BeExactly ($result.About | ConvertTo-Json -Depth 30)
        $raw.About.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $requests.Count | Should -Be 0
    }

    It 'keeps the 31-day Purview window until the 15-minute cache expires or Force refreshes it' {
        $now = [datetime]::new(2026, 3, 1, 12, 0, 0, [DateTimeKind]::Utc)
        Mock -ModuleName M365Internals Get-Date { $now }

        $initial = Get-M365AdminCopilotOverview -Name Security
        $requests.Clear()
        $now = $now.AddMinutes(15).AddSeconds(-1)
        $warm = Get-M365AdminCopilotOverview -Name Security
        $requests.Count | Should -Be 0
        $warm.OversharingRecommendation.Uri | Should -BeExactly $initial.OversharingRecommendation.Uri

        $now = $now.AddSeconds(1)
        foreach ($refresh in $false, $true) {
            $requests.Clear()
            $security = Get-M365AdminCopilotOverview -Name Security -Force:$refresh
            $requests.Count | Should -Be 9
            $scenarios = @{ OversharingRecommendation = 13; ComplianceRecommendation = 14; DataLeakRecommendation = 15 }
            foreach ($name in $scenarios.Keys) {
                $query = [System.Web.HttpUtility]::ParseQueryString(([uri]$security.$name.Uri).Query)
                $query['filter'] | Should -Match "P4AIAdhocQuery$($scenarios[$name])"
                $query['startTime'] | Should -BeExactly $now.AddDays(-31).ToString('o')
                $query['endTime'] | Should -BeExactly $now.ToString('o')
            }
            $now = $now.AddMinutes(1)
        }
    }

    It 'shares the warm cache when <Name> prewarms All and a standalone Force refreshes it' -ForEach @(
        @{ Name = 'Overview'; RemainingReads = 21 }
        @{ Name = 'Usage'; RemainingReads = 24 }
        @{ Name = 'About'; RemainingReads = 29 }
    ) {
        $prewarm = Get-M365AdminCopilotOverview -Name $Name
        $requests.Clear()

        $result = Get-M365AdminCopilotOverview -Name All
        $requests.Count | Should -Be $RemainingReads
        $result.Overview.PinPolicy.Snapshot | Should -Be $prewarm.PinPolicy.Snapshot
        $result.About.LicenseAssignmentDate.Snapshot | Should -Be $prewarm.LicenseAssignmentDate.Snapshot
        if ($Name -ne 'Usage') {
            $result.Overview.SubscribedSkus.Snapshot | Should -Be $prewarm.SubscribedSkus.Snapshot
        }

        $fresh = Get-M365AdminCopilotOverview -Name About -Force
        $warmOverview = Get-M365AdminCopilotOverview -Name Overview
        $warmUsage = Get-M365AdminCopilotOverview -Name Usage
        $fresh.PinPolicy.Snapshot | Should -Not -Be $prewarm.PinPolicy.Snapshot
        $warmUsage.PinPolicy.Snapshot | Should -Be $fresh.PinPolicy.Snapshot
        $warmOverview.LicenseAssignmentDate.Snapshot | Should -Be $fresh.LicenseAssignmentDate.Snapshot
        $warmOverview.SubscribedSkus.Snapshot | Should -Be $fresh.SubscribedSkus.Snapshot
        $requests.Count | Should -Be ($RemainingReads + 6)
    }

    It 'retries a null read later and shares the first successful value even with Force' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $requests.Add($Uri)
            if ($requests.Count -gt 1) {
                [pscustomobject]@{ Value = 'assigned' }
            }
        } -ParameterFilter { $Uri -clike '*/getcopilotlicenseassignmentdate' }
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { [pscustomobject]@{} }

        $result = Get-M365AdminCopilotOverview -Force

        $result.Overview.LicenseAssignmentDate | Should -BeNullOrEmpty
        $result.Usage.LicenseAssignmentDate.Value | Should -BeExactly 'assigned'
        $result.About.LicenseAssignmentDate.Value | Should -BeExactly 'assigned'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 36
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 2 -ParameterFilter {
            $Uri -clike '*/getcopilotlicenseassignmentdate'
        }
    }

    It 'stops at the first required read failure' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Fixture failure' } -ParameterFilter {
            $Uri -clike '*/getcopilotlicenseassignmentdate'
        }

        { Get-M365AdminCopilotOverview -Force } | Should -Throw '*Failed to retrieve M365 admin portal data*'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 3
    }

    It 'projects an Unavailable result for a Purview failure and continues reading' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Fixture Purview failure' } -ParameterFilter {
            $Uri -clike '*/getNexusBootInfo'
        }

        $result = Get-M365AdminCopilotOverview -Force

        $result.Security.PurviewBootInfo.Status | Should -BeExactly 'Unavailable'
        $result.About.Discover.Snapshot | Should -Not -BeNullOrEmpty
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 35
    }

    It 'preserves the subscribed SKU envelope with <SkuCount> entries' -ForEach @(
        @{ SkuCount = 0 }
        @{ SkuCount = 1 }
    ) {
        if ($SkuCount -eq 0) {
            Mock -ModuleName M365Internals Invoke-M365PortalRequest { [pscustomobject]@{ value = @() } } -ParameterFilter {
                $Uri -clike '*/subscribedSkus'
            }
        }
        else {
            Mock -ModuleName M365Internals Invoke-M365PortalRequest { [pscustomobject]@{ value = @([pscustomobject]@{ skuId = 'fixture-sku' }) } } -ParameterFilter {
                $Uri -clike '*/subscribedSkus'
            }
        }

        $result = Get-M365AdminCopilotOverview -RawJson -Force | ConvertFrom-Json

        foreach ($section in 'Overview', 'About') {
            ($result.$section.SubscribedSkus.value -is [array]) | Should -BeTrue
            $result.$section.SubscribedSkus.value.Count | Should -Be $SkuCount
        }
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri -clike '*/subscribedSkus'
        }
    }
}
