Describe 'Get-M365AdminIntegratedAppSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Get-M365Cache {}
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Set-M365Cache {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            [pscustomobject]@{
                apps                               = @()
                external3PAgents                   = @()
                totalCount                         = 0
                isTotalCountAvailable              = $true
                isAvailableAppsMosPagingSupported  = $true
                errorMessage                       = $null
                statusCode                         = '200'
                statusCodeCategory                 = 'Success'
            }
        }
    }

    It 'uses one exact Blocked GET and preserves the envelope in <Mode> mode' -ForEach @(
        @{ Mode = 'default'; Options = @{}; ClearCount = 0 }
        @{ Mode = 'raw'; Options = @{ Raw = $true }; ClearCount = 0 }
        @{ Mode = 'JSON'; Options = @{ RawJson = $true; Force = $true }; ClearCount = 1 }
    ) {
        $blockedPath = '/fd/addins/api/availableApps?workloads=MetaOS&pagingMode=true&availability=Blocked&sortBy=Name&sortOrder=Asc'
        $result = Get-M365AdminIntegratedAppSetting -Name BlockedApps @Options

        if ($Options.RawJson) {
            $result | Should -BeOfType ([string])
            $result = $result | ConvertFrom-Json
        }

        if ($Options.Raw -or $Options.RawJson) {
            $result.PSObject.Properties.Name | Should -Not -Contain 'RawData'
            $result.PSObject.Properties.Name | Should -Not -Contain 'ItemName'
        }
        else {
            $result.PSObject.TypeNames | Should -Contain 'M365Admin.IntegratedAppSetting.BlockedApps'
            $result.ItemName | Should -BeExactly 'BlockedApps'
            $result.Category | Should -BeExactly 'Integrated apps'
            $result.Endpoint | Should -BeExactly $blockedPath
            $result.RawData.apps | Should -BeNullOrEmpty
        }

        ($result.apps -is [array]) | Should -BeTrue
        $result.apps.Count | Should -Be 0
        ($result.external3PAgents -is [array]) | Should -BeTrue
        $result.external3PAgents.Count | Should -Be 0
        $result.totalCount.GetType().Name | Should -BeIn @('Int32', 'Int64')
        $result.totalCount | Should -Be 0
        $result.isTotalCountAvailable | Should -BeOfType ([bool])
        $result.isAvailableAppsMosPagingSupported | Should -BeOfType ([bool])
        $result.PSObject.Properties.Name | Should -Contain 'errorMessage'
        ($null -eq $result.errorMessage) | Should -BeTrue
        $result.statusCode | Should -BeOfType ([string])
        $result.statusCodeCategory | Should -BeOfType ([string])

        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri -ceq 'https://admin.cloud.microsoft/fd/addins/api/availableApps?workloads=MetaOS&pagingMode=true&availability=Blocked&sortBy=Name&sortOrder=Asc' -and
            $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
        }
        $lookupCount = if ($Options['Force']) { 0 } else { 1 }
        Should -Invoke Get-M365Cache -ModuleName M365Internals -Times $lookupCount -Exactly -ParameterFilter {
            $CacheKey -eq 'M365AdminIntegratedAppSetting:BlockedApps'
        }
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $CacheKey -eq 'M365AdminIntegratedAppSetting:BlockedApps'
        }
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times $ClearCount -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times $ClearCount -Exactly -ParameterFilter {
            $CacheKey -eq 'M365AdminIntegratedAppSetting:BlockedApps'
        }
    }

    It 'keeps the Available and default bundle on the legacy query and key' {
        $available = Get-M365AdminIntegratedAppSetting -Name AvailableApps
        $bundle = Get-M365AdminIntegratedAppSetting -Raw

        $available.ItemName | Should -BeExactly 'AvailableApps'
        ($bundle.PSObject.Properties.Name -join ',') |
            Should -BeExactly 'Settings,AppCatalog,AvailableApps,ActionableApps,PopularAppRecommendations'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 6 -Exactly
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter {
            $Uri -ceq 'https://admin.cloud.microsoft/fd/addins/api/availableApps?workloads=MetaOS' -and $Method -eq 'Get'
        }
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Uri -like '*availability=*'
        }
        Should -Invoke Get-M365Cache -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter {
            $CacheKey -eq 'M365AdminIntegratedAppSetting:AvailableApps'
        }
    }

    It 'propagates the shared transport failure without caching or retrying' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Fixture request failed.' }

        { Get-M365AdminIntegratedAppSetting -Name BlockedApps } |
            Should -Throw '*Failed to retrieve M365 admin portal data for the requested endpoint*'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 0 -Exactly
    }
}
