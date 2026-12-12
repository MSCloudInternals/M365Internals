InModuleScope M365Internals {
    Describe 'M365 portal cache isolation' {
        AfterEach {
            Clear-M365Cache -CacheKey 'CacheIsolationFixture' -TenantId 'synthetic-tenant'
        }

        It 'isolates nested responses and entry metadata from writers and readers' {
            $key = @{ CacheKey = 'CacheIsolationFixture'; TenantId = 'synthetic-tenant' }
            $response = ConvertFrom-Json '{"nested":{"items":[{"name":"original"}],"empty":[]}}'
            $response.PSObject.TypeNames.Insert(0, 'M365.SyntheticResponse')
            $written = Set-M365Cache @key -Value $response
            $written.Value.nested.items[0].name = 'changed after write'
            $written.NotValidAfter = (Get-Date).AddDays(-1)

            $firstRead = Get-M365Cache @key
            $firstRead.PSObject.TypeNames[0] | Should -BeExactly 'M365.CacheEntry'
            $firstRead.Value.PSObject.TypeNames[0] | Should -BeExactly 'M365.SyntheticResponse'
            ($firstRead.Value.nested.items -is [array]) | Should -BeTrue
            $firstRead.Value.nested.items.Count | Should -Be 1
            $firstRead.Value.nested.items[0].name | Should -BeExactly 'original'
            ($firstRead.Value.nested.empty -is [array]) | Should -BeTrue
            $firstRead.Value.nested.empty.Count | Should -Be 0
            $firstRead.Value.nested.items[0].name = 'changed after read'
            $firstRead.NotValidAfter = (Get-Date).AddDays(-1)

            (Get-M365Cache @key).Value.nested.items[0].name | Should -BeExactly 'original'
        }
    }
}
