Describe 'Get-M365AdminCopilotOverview' {
    BeforeEach {
        InModuleScope M365Internals {
            $script:previousCopilotTestCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
        }

        $global:copilotOverviewTest = @{
            Requests = [System.Collections.Generic.List[object]]::new()
            SnapshotOffset = 0
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'offline-copilot-tenant' }
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $global:copilotOverviewTest.Requests.Add([pscustomobject]@{
                Uri = $Uri
                Method = $Method
                Headers = $Headers
            })
            [pscustomobject]@{ Snapshot = $global:copilotOverviewTest.SnapshotOffset + $global:copilotOverviewTest.Requests.Count }
        }
    }

    AfterEach {
        InModuleScope M365Internals {
            $script:m365CacheStore = $script:previousCopilotTestCache
            Remove-Variable previousCopilotTestCache -Scope Script
        }
        Remove-Variable copilotOverviewTest -Scope Global
    }

    It 'issues 35 distinct GETs in <Mode> mode and reuses the same payloads across views' -ForEach @(
        @{ Mode = 'cold default'; Prewarm = $false; Options = @{} }
        @{ Mode = 'warm forced All'; Prewarm = $true; Options = @{ Name = 'All'; Force = $true } }
    ) {
        if ($Prewarm) {
            $previous = Get-M365AdminCopilotOverview
            $global:copilotOverviewTest.Requests.Clear()
            $global:copilotOverviewTest.SnapshotOffset = 100
        }

        $result = Get-M365AdminCopilotOverview @Options
        $requests = $global:copilotOverviewTest.Requests
        $requests.Count | Should -Be 35
        @($requests | Where-Object Method -CNE 'Get').Count | Should -Be 0
        @($requests | Group-Object Uri -CaseSensitive | Where-Object Count -gt 1).Count | Should -Be 0
        foreach ($path in '/admin/api/settings/company/copilotpolicy/pin',
            '/admin/api/Copilot/getcopilotlicenseassignmentdate', '/fd/MSGraph/v1.0/subscribedSkus') {
            $shared = @($requests | Where-Object Uri -CEQ "https://admin.cloud.microsoft$path")
            $shared.Count | Should -Be 1
            $shared[0].Headers | Should -BeNullOrEmpty
        }

        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly 'Overview,Security,Usage,About'
        foreach ($name in $result.PSObject.Properties.Name) {
            $result.$name.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.CopilotOverview.$name"
        }
        $result.Usage.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $result.About.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $result.Usage.LicenseAssignmentDate.Snapshot | Should -Be $result.Overview.LicenseAssignmentDate.Snapshot
        $result.About.LicenseAssignmentDate.Snapshot | Should -Be $result.Overview.LicenseAssignmentDate.Snapshot
        $result.About.SubscribedSkus.Snapshot | Should -Be $result.Overview.SubscribedSkus.Snapshot
        if ($Prewarm) {
            $result.Overview.PinPolicy.Snapshot | Should -Not -Be $previous.Overview.PinPolicy.Snapshot
        }

        $warm = Get-M365AdminCopilotOverview -Name aLl -Raw
        $warm.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotOverview'
        Get-M365AdminCopilotOverview -RawJson | Should -BeExactly ($result | ConvertTo-Json -Depth 30)
        Get-M365AdminCopilotOverview -Name aBoUt -RawJson | Should -BeExactly ($result.About | ConvertTo-Json -Depth 30)
        $warm.About.PinPolicy.Snapshot | Should -Be $result.Overview.PinPolicy.Snapshot
        $global:copilotOverviewTest.Requests.Count | Should -Be 35
    }

    It 'shares the warm cache when <Name> prewarms All and a standalone Force refreshes it' -ForEach @(
        @{ Name = 'Overview'; RemainingReads = 21 }
        @{ Name = 'Usage'; RemainingReads = 24 }
        @{ Name = 'About'; RemainingReads = 29 }
    ) {
        $prewarm = Get-M365AdminCopilotOverview -Name $Name
        $global:copilotOverviewTest.Requests.Clear()

        $result = Get-M365AdminCopilotOverview -Name All
        $global:copilotOverviewTest.Requests.Count | Should -Be $RemainingReads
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
        $global:copilotOverviewTest.Requests.Count | Should -Be ($RemainingReads + 6)
    }

    It 'retries a null read later and shares the first successful value even with Force' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $global:copilotOverviewTest.Requests.Add($Uri)
            if ($global:copilotOverviewTest.Requests.Count -gt 1) {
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
