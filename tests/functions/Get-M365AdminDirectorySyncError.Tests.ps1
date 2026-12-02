InModuleScope M365Internals {
    Describe 'Get-M365AdminDirectorySyncError output' {
        BeforeEach {
            Clear-M365Cache -CacheKey 'M365AdminDirectorySyncError:List'
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365AdminRestMethod { throw 'Unexpected portal request' }
        }

        AfterEach {
            Clear-M365Cache -CacheKey 'M365AdminDirectorySyncError:List'
        }

        It 'returns one JSON array with <Count> rows on refresh and cache hit' -ForEach @(
            @{ Count = 0; ExpectedIds = @() }
            @{ Count = 1; ExpectedIds = @('first') }
            @{ Count = 2; ExpectedIds = @('first', 'second') }
        ) {
            $rows = @(foreach ($id in $ExpectedIds) { [pscustomobject]@{ id = $id } })
            Mock Invoke-M365AdminRestMethod { return ,$rows } -ParameterFilter {
                $Path -eq '/admin/api/dirsyncerrors/listdirsyncerrors' -and $Method -eq 'Post'
            }

            $fresh = @(Get-M365AdminDirectorySyncError -Force -RawJson)
            $cached = @(Get-M365AdminDirectorySyncError -RawJson)
            $fresh.Count | Should -Be 1
            $fresh[0] | Should -BeOfType [string]
            $cached.Count | Should -Be 1
            $cached[0] | Should -BeExactly $fresh[0]

            $items = ConvertFrom-Json -InputObject $fresh[0] -NoEnumerate
            ($items -is [array]) | Should -BeTrue
            $items.Count | Should -Be $Count
            for ($index = 0; $index -lt $Count; $index++) {
                $items[$index].id | Should -BeExactly $ExpectedIds[$index]
            }

            $plain = Get-M365AdminDirectorySyncError
            $plain.PSObject.TypeNames | Should -Contain 'M365Admin.DirectorySyncError'
            ($plain.RawData -is [array]) | Should -BeTrue
            $plain.Items.Count | Should -Be $Count
            $raw = @(Get-M365AdminDirectorySyncError -Raw)
            $raw.Count | Should -Be $Count
            for ($index = 0; $index -lt $Count; $index++) {
                $raw[$index].id | Should -BeExactly $ExpectedIds[$index]
            }
            Should -Invoke Invoke-M365AdminRestMethod -Times 1 -Exactly
        }

        It 'keeps a response envelope as a JSON object with its nested array' {
            Mock Invoke-M365AdminRestMethod { [pscustomobject]@{ value = @([pscustomobject]@{ id = 'first' }) } }
            $json = Get-M365AdminDirectorySyncError -Force -RawJson
            $envelope = ConvertFrom-Json -InputObject $json -NoEnumerate
            $envelope | Should -BeOfType [pscustomobject]
            ($envelope.value -is [array]) | Should -BeTrue
            $envelope.value.Count | Should -Be 1
            $envelope.value[0].id | Should -BeExactly 'first'
            (Get-M365AdminDirectorySyncError -RawJson) | Should -BeExactly $json
            Should -Invoke Invoke-M365AdminRestMethod -Times 1 -Exactly
        }
    }

    Describe 'Resolve-M365AdminOutput raw JSON selection' {
        It 'returns PowerShell null for a genuine raw null even when a default is supplied' {
            $result = Resolve-M365AdminOutput -DefaultValue @('fallback') -RawValue $null -RawJson
            ($null -eq $result) | Should -BeTrue
        }

        It 'uses the intact default array when RawValue is omitted' {
            $json = Resolve-M365AdminOutput -DefaultValue @('first') -RawJson
            $items = ConvertFrom-Json -InputObject $json -NoEnumerate
            ($items -is [array]) | Should -BeTrue
            $items.Count | Should -Be 1
            $items[0] | Should -BeExactly 'first'
        }
    }
}
