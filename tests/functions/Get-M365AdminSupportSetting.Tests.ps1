InModuleScope M365Internals {
    Describe 'Get-M365AdminSupportSetting' {
        BeforeEach {
            $script:previousSupportCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { throw 'Unexpected support request' }
        }

        AfterEach {
            $script:m365CacheStore = $script:previousSupportCache
            Remove-Variable -Scope Script -Name previousSupportCache
        }

        It 'reads <View> once across default, Raw and RawJson' -ForEach @(
            @{ View = 'DefaultMinimizeSupportWidget'; Route = '/api/concierge/DefaultMinimizeSupportWidget'; Json = 'false' }
            @{ View = 'FeatureSettings'; Route = '/api/concierge/FeatureSettings'; Json = '{"BizAssistPlacements":{},"IsUpSellEnable":false}' }
            @{ View = 'LazyLoadingConfig'; Route = '/api/concierge/GetLazyLodingConfig'; Json = '{"SupportLanguages":[],"TimeZones":[{"Id":"UTC"}]}' }
            @{ View = 'IsInfrequentUser'; Route = '/api/concierge/IsInfrequentUser'; Json = 'true' }
            @{ View = 'IsMCBubbleEnable'; Route = '/api/concierge/IsMCBubbleEnable'; Json = 'false' }
            @{ View = 'ShowGuidedSupportJourney'; Route = '/api/concierge/ShowGuidedSupportJourney'; Json = 'true' }
            @{ View = 'SupportVendors'; Route = '/api/tenantauthorization/SupportVendors'; Json = '{"DirectSupport":null,"Partners":[]}' }
        ) {
            Mock Invoke-M365PortalRequest { ConvertFrom-Json -InputObject $Json } -ParameterFilter {
                $Headers['x-adminapp-request'] -ceq '/homepage' -and $Method -eq 'Get' -and $Uri -ceq "https://admin.cloud.microsoft$Route" -and $null -eq $Body
            }
            $typed = Get-M365AdminSupportSetting -Name $View.ToLowerInvariant()
            $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.SupportSetting.$View"
            $typed.Endpoint | Should -BeExactly $Route
            if ($typed.RawData -is [bool]) { $typed.Value | Should -Be $typed.RawData }
            $raw = Get-M365AdminSupportSetting $View -Raw
            $decoded = Get-M365AdminSupportSetting $View -RawJson | ConvertFrom-Json
            foreach ($value in $typed.RawData, $raw, $decoded) {
                ConvertTo-Json -InputObject $value -Depth 5 -Compress | Should -BeExactly $Json
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
        }

        It 'keeps the default view warm when a flag is refreshed' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ IsUpSellEnable = $true } } -ParameterFilter { $Uri -like '*/FeatureSettings' }
            Mock Invoke-M365PortalRequest { $false } -ParameterFilter { $Uri -like '*/IsInfrequentUser' }
            (Get-M365AdminSupportSetting).IsUpSellEnable | Should -BeTrue
            Get-M365AdminSupportSetting IsInfrequentUser -Raw | Should -BeFalse
            Get-M365AdminSupportSetting IsInfrequentUser -Raw -Force | Should -BeFalse
            (Get-M365AdminSupportSetting FeatureSettings).IsUpSellEnable | Should -BeTrue
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3
        }
    }
}
