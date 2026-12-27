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

        It 'filters before paging and keeps the complete cached response and opaque context' {
            Mock Invoke-M365AdminRestMethod {
                [pscustomobject]@{
                    ObjectsWithErrorsList = @(
                        [pscustomobject]@{ Id = 'a'; Kind = 'User'; State = 'open' }
                        [pscustomobject]@{ Id = 'b'; Kind = 'Group'; State = 'open' }
                        [pscustomobject]@{ Id = 'c'; Kind = 'User'; State = 'closed' }
                        [pscustomobject]@{ Id = 'd'; Kind = 'user'; State = 'OPEN' }
                        [pscustomobject]@{ Id = 'e' }
                    )
                    ListContext = 'opaque'
                    IsLastPage = $false
                }
            } -ParameterFilter {
                $Path -ceq '/admin/api/dirsyncerrors/listdirsyncerrors' -and $Method -eq 'Post' -and
                    $Body -is [hashtable] -and $Body.Count -eq 0
            }
            $filter = @{ Kind = 'user'; State = 'open' }
            $page = Get-M365AdminDirectorySyncError -Filter $filter -Skip 1 -First 1
            $page.Items.Count | Should -Be 1
            $page.Items[0].Id | Should -BeExactly 'd'
            $page.RawData[0].Id = 'changed'
            (Get-M365AdminDirectorySyncError -Filter $filter -Raw).Id | Should -Be @('a', 'd')
            (Get-M365AdminDirectorySyncError -First 1 -RawJson) | Should -Match '^\['
            (Get-M365AdminDirectorySyncError -Skip 5 -RawJson) | Should -BeExactly '[]'
            (Get-M365AdminDirectorySyncError -Filter @{ Kind = '*' } -RawJson) | Should -BeExactly '[]'
            $all = Get-M365AdminDirectorySyncError -Raw
            $all.ObjectsWithErrorsList.Count | Should -Be 5
            $all.ListContext | Should -BeExactly 'opaque'
            $all.IsLastPage | Should -BeFalse
            Should -Invoke Invoke-M365AdminRestMethod -Times 1 -Exactly
            $null = Get-M365AdminDirectorySyncError -First 1 -Force
            Should -Invoke Invoke-M365AdminRestMethod -Times 2 -Exactly
        }

        It 'bounds local pages over a bare array and preserves the unselected default' {
            Mock Invoke-M365AdminRestMethod { return ,@(1..1001) }
            (Get-M365AdminDirectorySyncError -Skip 0).Items.Count | Should -Be 100
            (Get-M365AdminDirectorySyncError -First 1000).Items.Count | Should -Be 1000
            (Get-M365AdminDirectorySyncError).Items.Count | Should -Be 1001
            @(Get-M365AdminDirectorySyncError -Skip 1001 -Raw).Count | Should -Be 0
        }

        It 'rejects invalid selections before connecting' {
            { Get-M365AdminDirectorySyncError -First 1001 } | Should -Throw
            { Get-M365AdminDirectorySyncError -First 0 } | Should -Throw
            { Get-M365AdminDirectorySyncError -Skip -1 } | Should -Throw
            { Get-M365AdminDirectorySyncError -Filter @{} } | Should -Throw
            { Get-M365AdminDirectorySyncError -Filter @{ Kind = 0 } } | Should -Throw
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365AdminRestMethod -Times 0 -Exactly
        }

        It 'distinguishes an empty result from a malformed list' {
            Mock Invoke-M365AdminRestMethod { [pscustomobject]@{ ObjectsWithErrorsList = @() } }
            (Get-M365AdminDirectorySyncError -First 1 -RawJson) | Should -BeExactly '[]'
            Mock Invoke-M365AdminRestMethod { [pscustomobject]@{ ObjectsWithErrorsList = 'bad' } }
            { Get-M365AdminDirectorySyncError -Force -First 1 } | Should -Throw '*no usable error list*'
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
