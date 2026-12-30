InModuleScope M365Internals {
    Describe 'M365 portal cache isolation' {
        AfterEach {
            Clear-M365Cache -CacheKey 'CacheIsolationFixture' -TenantId 'synthetic-tenant'
        }

        It 'prunes unread expired entries on write while retaining live entries across tenants' {
            Clear-M365Cache -All
            try {
                Mock Get-Date { [datetime]'2040-01-01T00:00:00' }
                $null = Set-M365Cache -CacheKey 'expired' -TenantId 'synthetic-tenant' -Value 1
                Mock Get-Date { [datetime]'2040-01-01T00:14:00' }
                $null = Set-M365Cache -CacheKey 'live' -TenantId 'another-tenant' -Value 2
                Mock Get-Date { [datetime]'2040-01-01T00:16:00' }
                $null = Set-M365Cache -CacheKey 'new' -TenantId 'synthetic-tenant' -Value 3

                $script:m365CacheStore.ContainsKey('synthetic-tenant::expired') | Should -BeFalse
                (Get-M365Cache -CacheKey 'live' -TenantId 'another-tenant').Value | Should -Be 2
                (Get-M365Cache -CacheKey 'new' -TenantId 'synthetic-tenant').Value | Should -Be 3
            }
            finally {
                Clear-M365Cache -All
            }
        }

        It 'isolates nested responses and entry metadata from writers and readers' {
            $key = @{ CacheKey = 'CacheIsolationFixture'; TenantId = 'synthetic-tenant' }
            $response = ConvertFrom-Json '{"nested":{"items":[{"name":"original"}],"empty":[]}}'
            $response.PSObject.TypeNames.Insert(0, 'M365.SyntheticResponse')
            $written = Set-M365Cache @key -Value $response
            $written.Value.nested.items[0].name = 'changed after write'
            $written.NotValidAfter = (Get-Date).ToUniversalTime().AddDays(-1)

            $firstRead = Get-M365Cache @key
            $firstRead.PSObject.TypeNames[0] | Should -BeExactly 'M365.CacheEntry'
            $firstRead.Value.PSObject.TypeNames[0] | Should -BeExactly 'M365.SyntheticResponse'
            ($firstRead.Value.nested.items -is [array]) | Should -BeTrue
            $firstRead.Value.nested.items.Count | Should -Be 1
            $firstRead.Value.nested.items[0].name | Should -BeExactly 'original'
            ($firstRead.Value.nested.empty -is [array]) | Should -BeTrue
            $firstRead.Value.nested.empty.Count | Should -Be 0
            $firstRead.Value.nested.items[0].name = 'changed after read'
            $firstRead.NotValidAfter = (Get-Date).ToUniversalTime().AddDays(-1)

            (Get-M365Cache @key).Value.nested.items[0].name | Should -BeExactly 'original'
        }

        It 'preserves ordered provider keys that shadow hashtable properties' {
            $key = @{ CacheKey = 'CacheIsolationFixture'; TenantId = 'synthetic-tenant' }
            $response = ConvertFrom-Json '{"Keys":"provider value","Id":1,"id":2,"nested":{"name":"original"}}' -AsHashtable
            $null = Set-M365Cache @key -Value $response
            $response['nested']['name'] = 'changed after write'

            $firstRead = (Get-M365Cache @key).Value
            ($firstRead.PSBase.Keys -join ',') | Should -BeExactly 'Keys,Id,id,nested'
            $firstRead['Keys'] | Should -BeExactly 'provider value'
            $firstRead['Id'] | Should -Be 1
            $firstRead['id'] | Should -Be 2
            $firstRead['nested']['name'] | Should -BeExactly 'original'
            $firstRead['nested']['name'] = 'changed after read'

            (Get-M365Cache @key).Value['nested']['name'] | Should -BeExactly 'original'
        }

        It 'copies ordered dictionaries while preserving order and key comparison' {
            $key = @{ CacheKey = 'CacheIsolationFixture'; TenantId = 'synthetic-tenant' }
            $caseSensitive = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
            $caseSensitive.Add('Id', 1)
            $caseSensitive.Add('id', 2)
            $response = [ordered]@{ First = @{ Name = 'original' }; Second = $caseSensitive.AsReadOnly() }
            $null = Set-M365Cache @key -Value $response
            $response['FIRST']['Name'] = 'changed after write'

            $firstRead = (Get-M365Cache @key).Value
            ($firstRead.PSBase.Keys -join ',') | Should -BeExactly 'First,Second'
            $firstRead['FIRST']['Name'] | Should -BeExactly 'original'
            ($firstRead['second'].PSBase.Keys -join ',') | Should -BeExactly 'Id,id'
            $firstRead['second']['Id'] | Should -Be 1
            $firstRead['second']['id'] | Should -Be 2
            $firstRead['second'].PSBase.IsReadOnly | Should -BeTrue
            $firstRead['First']['Name'] = 'changed after read'

            (Get-M365Cache @key).Value['First']['Name'] | Should -BeExactly 'original'
        }
    }
}
