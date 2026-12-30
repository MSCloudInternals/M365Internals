InModuleScope M365Internals {
    Describe 'Get-M365AdminIntegratedAppSetting' {
        BeforeEach {
            $store = $script:m365CacheStore
            $prune = $script:m365CacheNextPruneAt
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
            Mock Update-M365PortalConnectionSettings {}
            $envelope = [pscustomobject]@{
                apps = @()
                external3PAgents = @()
                totalCount = 0
                isTotalCountAvailable = $true
                isAvailableAppsMosPagingSupported = $true
                errorMessage = $null
                statusCode = '200'
                statusCodeCategory = 'Success'
            }
            Mock Invoke-M365PortalRequest { $envelope }
        }

        AfterEach {
            $script:m365CacheStore = $store
            $script:m365CacheNextPruneAt = $prune
        }

        It 'refreshes BlockedApps only on Force and shares the result across output modes' {
            $path = '/fd/addins/api/availableApps?workloads=MetaOS&pagingMode=true&availability=Blocked&sortBy=Name&sortOrder=Asc'
            $first = Get-M365AdminIntegratedAppSetting -Name BlockedApps
            $first.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.IntegratedAppSetting.BlockedApps'
            $first.ItemName | Should -BeExactly 'BlockedApps'
            $first.Category | Should -BeExactly 'Integrated apps'
            $first.Endpoint | Should -BeExactly $path
            $first.totalCount | Should -Be 0
            $expected = ConvertTo-Json -InputObject $envelope -Compress
            ConvertTo-Json -InputObject $first.RawData -Compress | Should -BeExactly $expected

            $envelope.totalCount = 1
            $envelope.apps = @([pscustomobject]@{ displayName = 'Example' })
            $json = Get-M365AdminIntegratedAppSetting -Name BlockedApps -RawJson
            $json | Should -BeOfType [string]
            ConvertTo-Json -InputObject (ConvertFrom-Json -InputObject $json) -Compress | Should -BeExactly $expected
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            $fresh = Get-M365AdminIntegratedAppSetting -Name BlockedApps -Force
            $fresh.totalCount | Should -Be 1
            $fresh.apps[0].displayName | Should -BeExactly 'Example'
            $raw = Get-M365AdminIntegratedAppSetting -Name BlockedApps -Raw
            ConvertTo-Json -InputObject $raw -Compress | Should -BeExactly (ConvertTo-Json -InputObject $envelope -Compress)
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$path" -and $Method -eq 'Get' -and !$Headers -and !$Body
            }
        }

        It 'keeps BlockedApps and AvailableApps separate in the same cache' {
            $envelope.totalCount = 3
            (Get-M365AdminIntegratedAppSetting -Name AvailableApps -Raw).totalCount | Should -Be 3
            $envelope.totalCount = 1
            (Get-M365AdminIntegratedAppSetting -Name BlockedApps -Raw).totalCount | Should -Be 1

            (Get-M365AdminIntegratedAppSetting -Name AvailableApps -Raw).totalCount | Should -Be 3
            (Get-M365AdminIntegratedAppSetting -Name BlockedApps -Raw).totalCount | Should -Be 1
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
        }

        It 'reuses AvailableApps in the default bundle without requesting the Blocked tab' {
            $available = Get-M365AdminIntegratedAppSetting -Name AvailableApps
            $bundle = Get-M365AdminIntegratedAppSetting -Raw
            $available.ItemName | Should -BeExactly 'AvailableApps'
            ($bundle.PSObject.Properties.Name -join ',') |
                Should -BeExactly 'Settings,AppCatalog,AvailableApps,ActionableApps,PopularAppRecommendations'
            Should -Invoke Invoke-M365PortalRequest -Times 5 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/fd/addins/api/availableApps?workloads=MetaOS' -and $Method -eq 'Get'
            }
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly -ParameterFilter { $Uri -like '*availability=*' }
        }

        It 'propagates a failed request and fetches again on the next read' {
            Mock Invoke-M365PortalRequest { throw 'Fixture request failed.' }
            { Get-M365AdminIntegratedAppSetting -Name BlockedApps } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
            Mock Invoke-M365PortalRequest { $envelope }
            (Get-M365AdminIntegratedAppSetting -Name BlockedApps).totalCount | Should -Be 0
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
        }
    }
}
