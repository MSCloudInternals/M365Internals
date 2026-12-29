InModuleScope M365Internals {
    Describe 'Get-M365AdminGroup manual pagination' {
        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            $script:requestedPageTokens = [System.Collections.Generic.List[object]]::new()
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                $script:requestedPageTokens.Add($Body.PageToken)
                $payload = if ($null -eq $Body.PageToken) {
                    @{ Marker = 'initial'; Groups = @(@{ Id = 'first-group' }); PageToken = 'opaque+/= token A' }
                }
                elseif ($Body.PageToken -ceq 'opaque+/= token A') {
                    @{ Marker = 'second'; Groups = @(@{ Id = 'second-group' }); PageToken = $null }
                }
                else {
                    @{ Marker = $Body.PageToken }
                }
                [pscustomobject]@{ Content = ($payload | ConvertTo-Json -Depth 4 -Compress) }
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'passes the returned continuation to a second call and reaches the last page' {
            $first = M365Internals\Get-M365AdminGroup -Name Groups -Raw
            $first.Groups.Id | Should -BeExactly 'first-group'
            $first.PageToken | Should -BeExactly 'opaque+/= token A'
            $script:requestedPageTokens.Count | Should -Be 1
            ($null -eq $script:requestedPageTokens[0]) | Should -BeTrue

            $second = M365Internals\Get-M365AdminGroup -Name Groups -PageToken $first.PageToken -Raw
            $second.Groups.Id | Should -BeExactly 'second-group'
            $second.PSObject.Properties.Name | Should -Contain 'PageToken'
            ($null -eq $second.PageToken) | Should -BeTrue
            $script:requestedPageTokens.Count | Should -Be 2
            $script:requestedPageTokens[1] | Should -BeExactly $first.PageToken
        }

        It 'keeps the default, Raw, and RawJson single-page output contracts' {
            $typed = Get-M365AdminGroup Groups
            $raw = Get-M365AdminGroup -Name Groups -Raw
            $json = Get-M365AdminGroup -Name Groups -RawJson

            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.Group.Groups'
            $typed.ItemName | Should -BeExactly 'Groups'
            $typed.Category | Should -BeExactly 'Groups'
            $typed.Endpoint | Should -BeExactly '/admin/api/groups/GetGroups'
            $typed.Groups.Id | Should -BeExactly 'first-group'
            $typed.RawData.Groups.Id | Should -BeExactly 'first-group'
            $raw.Groups.Id | Should -BeExactly 'first-group'
            $raw.PSObject.Properties.Name | Should -Not -Contain 'RawData'
            $json | Should -BeOfType [string]
            ($json | ConvertFrom-Json -AsHashtable).Keys | Should -Not -Contain 'RawData'
            ($json | ConvertFrom-Json).Groups.Id | Should -BeExactly 'first-group'
            $script:requestedPageTokens.Count | Should -Be 1
        }

        It 'forwards opaque tokens exactly and isolates cached pages' {
            $tokenA = 'opaque+/= token A'
            $tokenB = 'opaque+/= token B'
            (Get-M365AdminGroup -PageToken $tokenA -Raw).Marker | Should -Be 'second'
            (Get-M365AdminGroup -PageToken $tokenB -Raw).Marker | Should -Be $tokenB
            (Get-M365AdminGroup -PageToken $tokenA -Raw).Marker | Should -Be 'second'
            (Get-M365AdminGroup -Raw).Marker | Should -Be 'initial'
            $script:requestedPageTokens.Count | Should -Be 3
            $script:requestedPageTokens[0] | Should -BeExactly $tokenA
            $script:requestedPageTokens[1] | Should -BeExactly $tokenB
            $script:requestedPageTokens[2] | Should -BeNullOrEmpty
            (@($script:m365CacheStore.Keys) -join ' ') | Should -Not -Match ([regex]::Escape($tokenA))
        }

        It 'bypasses only the requested page cache with Force' {
            $null = Get-M365AdminGroup -PageToken 'a' -Raw
            $null = Get-M365AdminGroup -PageToken 'b' -Raw
            $null = Get-M365AdminGroup -PageToken 'a' -Raw -Force
            $null = Get-M365AdminGroup -PageToken 'b' -Raw
            $script:requestedPageTokens.Count | Should -Be 3
        }

        It 'skips the cache read on a forced Groups request' {
            Mock Get-M365Cache { throw 'Unexpected cache read.' }

            (Get-M365AdminGroup -PageToken 'a' -Raw -Force).Marker | Should -BeExactly 'a'
            Should -Invoke Get-M365Cache -Exactly -Times 0
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
        }

        It 'preserves RawJson output for a page token' {
            $result = Get-M365AdminGroup -PageToken 'token' -RawJson | ConvertFrom-Json
            $result.Marker | Should -Be 'token'
        }

        It 'preserves the typed output contract for a page token' {
            $result = Get-M365AdminGroup -PageToken 'token'
            $result.PSObject.TypeNames | Should -Contain 'M365Admin.Group.Groups'
        }

        It 'treats <Case> Groups content as no data without caching it' -ForEach @(
            @{ Case = 'blank'; Content = '  ' }
            @{ Case = 'absent'; Content = $null }
            @{ Case = 'JSON null'; Content = 'null' }
        ) {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Content = $Content } }

            $typed = Get-M365AdminGroup -ErrorAction Stop
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.Group.Groups'
            ($null -eq $typed.RawData) | Should -BeTrue
            Get-M365AdminGroup -RawJson -ErrorAction Stop | Should -BeNullOrEmpty
            Get-M365Cache -CacheKey 'M365AdminGroup:Groups' | Should -BeNullOrEmpty
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
        }

        It 'preserves <Count>-item arrays in typed and JSON output and streams raw rows' -ForEach @(
            @{ Count = 0; Content = '[]' }
            @{ Count = 1; Content = '[{"Id":"only"}]' }
            @{ Count = 2; Content = '[{"Id":"first"},{"Id":"second"}]' }
        ) {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Content = $Content } }

            $typed = Get-M365AdminGroup -ErrorAction Stop
            ($typed.RawData -is [array]) | Should -BeTrue
            $typed.RawData.Count | Should -Be $Count
            $typed.Items.Count | Should -Be $Count
            (Get-M365AdminGroup -RawJson) -replace '\s', '' | Should -BeExactly $Content
            $raw = @(Get-M365AdminGroup -Raw)
            $raw.Count | Should -Be $Count
            if ($Count -gt 0) {
                ($raw[0] -is [array]) | Should -BeFalse
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
        }

        It 'passes a date-shaped PageToken through cold and cached views verbatim' {
            $token = '2026-01-02T03:04:05.000+00:00'
            Mock Invoke-M365PortalRequest {
                $script:requestedPageTokens.Add($Body.PageToken)
                [pscustomobject]@{ Content = ('{"Groups":[{"Created":"2025-06-01T12:30:00Z"}],"PageToken":"' + $token + '"}') }
            }

            $first = Get-M365AdminGroup -Raw
            $first.Groups[0].Created | Should -BeOfType [datetime]
            $first.PageToken | Should -BeOfType [string]
            $first.PageToken | Should -BeExactly $token
            (Get-M365AdminGroup).PageToken | Should -BeExactly $token
            (Get-M365AdminGroup -RawJson | ConvertFrom-Json -DateKind String).PageToken | Should -BeExactly $token
            $null = Get-M365AdminGroup -PageToken $first.PageToken
            $script:requestedPageTokens.Count | Should -Be 2
            $script:requestedPageTokens[1] | Should -BeExactly $token
        }

        It 'reports malformed Groups JSON without exposing provider text or caching it' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Content = 'synthetic-provider-text' } }

            $failure = { Get-M365AdminGroup -ErrorAction Stop } | Should -Throw -PassThru
            $failure.Exception.Message | Should -BeExactly 'Could not decode the Groups JSON response.'
            ($failure | Out-String) | Should -Not -Match 'synthetic-provider-text'
            Get-M365Cache -CacheKey 'M365AdminGroup:Groups' | Should -BeNullOrEmpty
        }

        It 'rejects PageToken for <View> before contacting the portal' -TestCases @(
            @{ View = 'Labels' }
            @{ View = 'Permissions' }
        ) {
            param($View)

            { Get-M365AdminGroup -Name $View -PageToken 'token' } | Should -Throw '*only for the Groups view*'
            Should -Invoke Update-M365PortalConnectionSettings -Times 0
            Should -Invoke Invoke-M365PortalRequest -Times 0
        }
    }
}
