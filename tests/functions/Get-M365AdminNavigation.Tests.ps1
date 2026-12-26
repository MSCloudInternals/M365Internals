InModuleScope M365Internals {
    Describe 'Get-M365AdminNavigation' {
        BeforeEach {
            Set-Variable -Name previousCache -Value $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{
                    Links = @([pscustomobject]@{ Target = $Uri; Hidden = $false; Children = @() })
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previousCache
        }

        It 'shapes <View> and reuses its payload across output modes' -ForEach @(
            @{ View = 'Primary'; Options = @{}; Route = '/admin/api/navigation'; Key = 'M365AdminNavigation' }
            @{ View = 'Async'; Options = @{ Async = $true }; Route = '/admin/api/navigation/async'; Key = 'M365AdminNavigation:Async' }
        ) {
            $typed = Get-M365AdminNavigation @Options
            $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.Navigation.$View"
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.GenericResult'
            $typed.Category | Should -BeExactly 'Navigation'
            $typed.ItemName | Should -BeExactly $View
            $typed.Endpoint | Should -BeExactly $Route

            $raw = Get-M365AdminNavigation @Options -Raw
            $json = Get-M365AdminNavigation @Options -RawJson
            $json | Should -BeOfType ([string])
            $decoded = ConvertFrom-Json -InputObject $json
            foreach ($payload in $typed.RawData, $raw, $decoded) {
                $payload.PSObject.Properties.Name | Should -BeExactly @('Links')
                ($payload.Links -is [array]) | Should -BeTrue
                $payload.Links[0].Target | Should -BeExactly "https://admin.cloud.microsoft$Route"
                $payload.Links[0].Hidden | Should -BeFalse
                ($payload.Links[0].Children -is [array]) | Should -BeTrue
                $payload.Links[0].Children.Count | Should -Be 0
            }
            $typed.Links[0].Target | Should -BeExactly $raw.Links[0].Target
            (Get-M365Cache -CacheKey $Key).Value.Links[0].Target | Should -BeExactly $raw.Links[0].Target
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Links = @() } }
            $fresh = Get-M365AdminNavigation @Options -Force
            ($fresh.Links -is [array]) | Should -BeTrue
            $fresh.Links.Count | Should -Be 0
            $cachedJson = Get-M365AdminNavigation @Options -Raw -RawJson
            ConvertTo-Json -InputObject (ConvertFrom-Json -InputObject $cachedJson) -Compress | Should -BeExactly '{"Links":[]}'
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and $null -eq $Body
            }
        }

        It 'keeps the primary navigation cached when an async refresh fails' {
            $first = Get-M365AdminNavigation
            $async = Get-M365AdminNavigation -Async
            $async.Links[0].Target | Should -Not -Be $first.Links[0].Target
            Mock Invoke-M365PortalRequest { throw 'Synthetic failure' }
            { Get-M365AdminNavigation -Async -Force } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            (Get-M365AdminNavigation).Links[0].Target | Should -BeExactly $first.Links[0].Target
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3
        }
    }
}
