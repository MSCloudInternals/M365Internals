InModuleScope M365Internals {
    Describe 'Settings responses through the portal parser and tenant cache' {
        BeforeEach {
            $session = $script:m365PortalSession
            $connection = $script:m365PortalConnection
            $store = $script:m365CacheStore
            $prune = $script:m365CacheNextPruneAt
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'fixture' }
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $script:sectionJson
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $session
            $script:m365PortalConnection = $connection
            $script:m365CacheStore = $store
            $script:m365CacheNextPruneAt = $prune
            $script:sectionJson = $null
        }

        Context 'Wire array <Json>' -ForEach @(
            @{ Json = '[]' }
            @{ Json = '[{"Id":1}]' }
            @{ Json = '[{"Id":1},{"Id":2}]' }
            @{ Json = '[[1,null]]' }
        ) {
            BeforeEach {
                $script:sectionJson = $Json
                $expected = ConvertFrom-Json -InputObject $Json -NoEnumerate
                $formatted = ConvertTo-Json -InputObject $expected
            }

            It 'streams <Name> rows and preserves one JSON array on cold, forced and cached reads' -ForEach @(
                @{ Getter = 'Get-M365AdminVivaSetting'; Name = 'Modules' }
                @{ Getter = 'Get-M365AdminPeopleSetting'; Name = 'ProfileCardProperties' }
                @{ Getter = 'Get-M365AdminCompanySetting'; Name = 'CustomThemes' }
                @{ Getter = 'Get-M365AdminTenantSetting'; Name = 'AccountSkus' }
            ) {
                & $Getter -Name $Name -RawJson | Should -BeExactly $formatted
                $rows = @(& $Getter -Name $Name -Raw)
                ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly $Json
                if ($rows.Count -and $rows[0] -isnot [array]) { $rows[0].Id = 99 }
                $default = @(& $Getter -Name $Name)
                if ($Name -eq 'CustomThemes') {
                    $default.Count | Should -Be 1
                    $default[0].PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CompanySetting.Theme'
                    ConvertTo-Json -InputObject $default[0].RawData -Compress | Should -BeExactly $Json
                    ConvertTo-Json -InputObject $default[0].Items -Compress | Should -BeExactly $Json
                }
                else {
                    ConvertTo-Json -InputObject $default -Compress | Should -BeExactly $Json
                }
                Should -Invoke Invoke-WebRequest -Times 1 -Exactly

                & $Getter -Name $Name -Force -Raw -RawJson | Should -BeExactly $formatted
                & $Getter -Name $Name -RawJson | Should -BeExactly $formatted
                Should -Invoke Invoke-WebRequest -Times 2 -Exactly
            }

            It 'keeps both nested profile sections in all output modes' {
                $default = Get-M365AdminPeopleSetting
                $raw = Get-M365AdminPeopleSetting -Raw
                $decoded = Get-M365AdminPeopleSetting -RawJson | ConvertFrom-Json
                foreach ($view in $default, $raw, $decoded) {
                    ConvertTo-Json -InputObject $view.ProfileCardProperties -Compress | Should -BeExactly $Json
                    ConvertTo-Json -InputObject $view.ConnectorProperties -Compress | Should -BeExactly $Json
                }
                Should -Invoke Invoke-WebRequest -Times 2 -Exactly
            }

            It 'shares the tenant SKU cache with Viva All and keeps the standalone Viva key separate' {
                Get-M365AdminTenantSetting -Name AccountSkus -RawJson | Should -BeExactly $formatted
                $default = Get-M365AdminVivaSetting -Name All
                Should -Invoke Invoke-WebRequest -Times 4 -Exactly
                $raw = Get-M365AdminVivaSetting -Raw -Force
                $decoded = Get-M365AdminVivaSetting -Raw -RawJson | ConvertFrom-Json
                foreach ($view in $default, $raw, $decoded) {
                    foreach ($field in 'Modules', 'Roles', 'GlintClient', 'AccountSkus') {
                        ConvertTo-Json -InputObject $view.$field -Compress | Should -BeExactly $Json
                    }
                }
                Should -Invoke Invoke-WebRequest -Times 8 -Exactly
                Get-M365AdminVivaSetting -Name AccountSkus -RawJson | Should -BeExactly $formatted
                Should -Invoke Invoke-WebRequest -Times 9 -Exactly
            }

            It 'preserves nested company sections and the two direct DataLocation reads' {
                $default = Get-M365AdminCompanySetting
                $raw = Get-M365AdminCompanySetting -Raw
                $decoded = Get-M365AdminCompanySetting -Name All -RawJson | ConvertFrom-Json
                foreach ($view in $default.RawData, $raw, $decoded) {
                    ConvertTo-Json -InputObject $view.Theme -Compress | Should -BeExactly $Json
                    ConvertTo-Json -InputObject $view.DataLocation.LocalDataLocation -Compress | Should -BeExactly $Json
                    ConvertTo-Json -InputObject $view.DataLocation.DataLocationAndCommitments -Compress | Should -BeExactly $Json
                }
                Should -Invoke Invoke-WebRequest -Times 9 -Exactly
            }
        }

        It 'isolates forced standalone Viva SKUs from the shared tenant and bundled view' {
            $script:sectionJson = '[{"Id":1}]'
            (Get-M365AdminTenantSetting -Name AccountSkus).Id | Should -Be 1
            $script:sectionJson = '[{"Id":2}]'
            (Get-M365AdminVivaSetting -Name AccountSkus).Id | Should -Be 2

            $script:sectionJson = 'null'
            $missing = Get-M365AdminVivaSetting -Name AccountSkus -Force
            $missing.PSTypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
            $missing.Reason | Should -BeExactly 'TenantSpecific'
            (Get-M365AdminVivaSetting).AccountSkus[0].Id | Should -Be 1
            (Get-M365AdminTenantSetting -Name AccountSkus).Id | Should -Be 1
            # Null is not cached. The next standalone read must refetch.
            $script:sectionJson = '[{"Id":3}]'
            (Get-M365AdminVivaSetting -Name AccountSkus).Id | Should -Be 3
            $script:sectionJson = '[{"Id":4}]'
            (Get-M365AdminTenantSetting -Name AccountSkus -Force).Id | Should -Be 4
            (Get-M365AdminVivaSetting -Name AccountSkus).Id | Should -Be 3
            Should -Invoke Invoke-WebRequest -Exactly -Times 5 -ParameterFilter { $Uri -like '*/tenant/accountSkus' }
        }

        It 'keeps <Json> intact for tenant SKUs and the nested Viva property' -ForEach @(
            @{ Json = 'null' }
            @{ Json = 'false' }
            @{ Json = '0' }
            @{ Json = '""' }
            @{ Json = '[null]' }
            @{ Json = '{"Id":1}' }
        ) {
            $script:sectionJson = $Json
            $skus = Get-M365AdminTenantSetting -Name AccountSkus
            $group = Get-M365AdminVivaSetting
            ConvertTo-Json -InputObject $group.AccountSkus -Compress | Should -BeExactly $Json
            if ($Json -eq '[null]') {
                $null -eq $skus | Should -BeTrue
                @(Get-M365AdminTenantSetting -Name AccountSkus -Raw).Count | Should -Be 1
            }
            else {
                ConvertTo-Json -InputObject $skus -Compress | Should -BeExactly $Json
            }
        }

        It 'types only SKU objects on default copies and leaves mixed raw rows alone' {
            $script:sectionJson = '[{"Id":1},null,false,0,"",[],[{"Id":2}],{"Id":3}]'
            $typed = @(Get-M365AdminTenantSetting -Name AccountSkus)
            $group = Get-M365AdminVivaSetting
            $raw = @(Get-M365AdminTenantSetting -Name AccountSkus -Raw)
            $rawGroup = Get-M365AdminVivaSetting -Raw
            foreach ($rows in $typed, $group.AccountSkus, $raw, $rawGroup.AccountSkus) {
                ConvertTo-Json -InputObject $rows -Depth 5 -Compress | Should -BeExactly $script:sectionJson
            }
            foreach ($i in 0, 7) {
                $typed[$i].PSTypeNames[0] | Should -BeExactly 'M365Admin.TenantSetting.AccountSkus'
                $group.AccountSkus[$i].PSTypeNames[0] | Should -BeExactly 'M365Admin.TenantSetting.AccountSkus'
                $raw[$i].PSTypeNames | Should -Not -Contain 'M365Admin.TenantSetting.AccountSkus'
                $rawGroup.AccountSkus[$i].PSTypeNames | Should -Not -Contain 'M365Admin.TenantSetting.AccountSkus'
            }
            Should -Invoke Invoke-WebRequest -Times 4 -Exactly
        }

        It 'leaves the original provider SKU object and array untyped' {
            $provider = @([pscustomobject]@{ Id = 1 })
            Mock Get-M365AdminPortalData { ,$provider }
            $row = Get-M365AdminTenantSetting -Name AccountSkus
            $row.PSTypeNames[0] | Should -BeExactly 'M365Admin.TenantSetting.AccountSkus'
            $provider[0].PSTypeNames | Should -Not -Contain 'M365Admin.TenantSetting.AccountSkus'
            $provider.PSTypeNames | Should -Not -Contain 'M365Admin.TenantSetting.AccountSkus'
        }

        It 'replaces an empty array with a singleton on refresh without losing the array' {
            $script:sectionJson = '[]'
            Get-M365AdminVivaSetting -Name Modules -RawJson | Should -BeExactly '[]'
            $script:sectionJson = '[false]'
            Get-M365AdminVivaSetting -Name Modules -RawJson | Should -BeExactly '[]'
            $rows = @(Get-M365AdminVivaSetting -Name Modules -Force -Raw)
            $rows.Count | Should -Be 1
            $rows[0] | Should -BeFalse
            (Get-M365AdminVivaSetting -Name Modules -RawJson) -replace '\s' | Should -BeExactly '[false]'
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'retains the JSON scalar <_> through the real cache' -ForEach 'false', '0', '""' {
            $script:sectionJson = $_
            Get-M365AdminPeopleSetting -Name Pronouns -RawJson | Should -BeExactly $script:sectionJson
            $value = Get-M365AdminPeopleSetting -Name Pronouns -Raw
            ConvertTo-Json -InputObject $value | Should -BeExactly $script:sectionJson
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
        }

        It 'marks <Case> unavailable and does not cache it' -ForEach @(
            @{ Case = 'no body'; Content = '' }
            @{ Case = 'JSON null'; Content = 'null' }
        ) {
            $script:sectionJson = $Content
            $missing = Get-M365AdminVivaSetting -Name Modules
            $missing.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
            $missing.Reason | Should -BeExactly 'TenantSpecific'
            $script:sectionJson = '[]'
            Get-M365AdminVivaSetting -Name Modules -RawJson | Should -BeExactly '[]'
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }
    }
}
