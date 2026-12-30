InModuleScope M365Internals {
    Describe 'Shared cache and admin access token deadlines' {
        BeforeAll {
            if ($IsLinux) {
                $previousTimeZone = $env:TZ
                $env:TZ = 'America/New_York'
                [TimeZoneInfo]::ClearCachedData()
            }
        }

        AfterAll {
            if ($IsLinux) {
                $env:TZ = $previousTimeZone
                [TimeZoneInfo]::ClearCachedData()
            }
        }

        BeforeEach {
            $previous = @{
                Store = $script:m365CacheStore
                Prune = $script:m365CacheNextPruneAt
                Connection = $script:m365PortalConnection
                Session = $script:m365PortalSession
                Headers = $script:m365PortalHeaders
            }
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'fixture' }
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            $key = 'M365AdminAccessToken:GraphAT:main'
            $slot = "fixture::$key"
            $clock = @{ NowUtc = [datetime]::new(2040, 1, 1, 12, 0, 0, [DateTimeKind]::Utc) }
            $provider = @{ ExpiresOnUtc = $clock.NowUtc.AddHours(1) }
            Mock Get-Date { $clock.NowUtc.ToLocalTime() }
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-RestMethod { 'provider-marker' }
            Mock Get-M365JwtTokenMetadata {
                if ($provider.ExpiresOnUtc) {
                    [pscustomobject]@{
                        Source = 'fixture'
                        ExpiresOnUtc = $provider.ExpiresOnUtc
                        FreshUntilUtc = $provider.ExpiresOnUtc.AddMinutes(-5)
                        Claims = [pscustomobject]@{ aud = 'fixture-audience'; tid = 'fixture'; scp = 'fixture-scope' }
                    }
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previous.Store
            $script:m365CacheNextPruneAt = $previous.Prune
            $script:m365PortalConnection = $previous.Connection
            $script:m365PortalSession = $previous.Session
            $script:m365PortalHeaders = $previous.Headers
        }

        It 'keeps broker reuse, freshness and publication independent of disabled data caching' {
            try {
                $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
                $original = $script:m365CacheStore[$slot]
                $freshness = $script:m365PortalConnection.TokenFreshUntilUtc
                Set-M365DataCachePolicy -Minutes 0
                $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
                Should -Invoke Invoke-RestMethod -Exactly -Times 1
                [object]::ReferenceEquals($original, $script:m365CacheStore[$slot]) | Should -BeTrue
                $script:m365PortalConnection.TokenFreshUntilUtc | Should -Be $freshness
                $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -Force
                $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
                Should -Invoke Invoke-RestMethod -Exactly -Times 2
                $script:m365CacheStore[$slot].NotValidAfter.ToUniversalTime() | Should -Be $clock.NowUtc.AddMinutes(55)
            }
            finally { Set-M365DataCachePolicy -Reset }
        }

        It 'writes a 55-minute entry for one hour of known lifetime and reuses it' {
            if ($IsLinux) {
                [TimeZoneInfo]::Local.GetUtcOffset($clock.NowUtc).TotalHours | Should -Be -5
            }
            $result = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Portal.AccessToken'
            $result.ExpiresOn | Should -Be $provider.ExpiresOnUtc
            $result.ExpiresOn.Kind | Should -Be ([DateTimeKind]::Utc)
            $result.Audience | Should -BeExactly 'fixture-audience'
            $script:m365CacheStore[$slot].NotValidAfter.ToUniversalTime() | Should -Be $clock.NowUtc.AddMinutes(55)

            $clock.NowUtc = $clock.NowUtc.AddMinutes(55).AddTicks(-1)
            (Get-M365AdminAccessToken -TokenType GraphAT -Scenario main).Token | Should -BeExactly 'provider-marker'
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
        }

        It 'publishes only with at least one full minute after the buffer: <Case>' -ForEach @(
            @{ Case = 'already expired'; Minutes = -1; Ticks = 0; Cached = $false }
            @{ Case = 'exact expiry'; Minutes = 0; Ticks = 0; Cached = $false }
            @{ Case = 'exact buffer'; Minutes = 5; Ticks = 0; Cached = $false }
            @{ Case = 'one tick below minimum'; Minutes = 6; Ticks = -1; Cached = $false }
            @{ Case = 'exact minimum'; Minutes = 6; Ticks = 0; Cached = $true }
        ) {
            $provider.ExpiresOnUtc = $clock.NowUtc.AddMinutes($Minutes).AddTicks($Ticks)
            $result = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            $result.Token | Should -BeExactly 'provider-marker'
            $result.ExpiresOn | Should -Be $provider.ExpiresOnUtc
            $script:m365CacheStore.ContainsKey($slot) | Should -Be $Cached
            if ($Cached) {
                $script:m365CacheStore[$slot].NotValidAfter.ToUniversalTime() | Should -Be $clock.NowUtc.AddMinutes(1)
            }
            $script:m365PortalSession.M365TokenMetadata.ExpiresOnUtc | Should -Be $provider.ExpiresOnUtc
            $script:m365PortalConnection.TokenFreshUntilUtc | Should -Be $provider.ExpiresOnUtc.AddMinutes(-5)
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
        }

        It 'checks the absolute cutoff of an overlong cache entry: <Case>' -ForEach @(
            @{ Case = 'one tick before cutoff'; Minutes = 5; Ticks = 1; Marker = 'cached-marker'; Dispatches = 0 }
            @{ Case = 'exact cutoff'; Minutes = 5; Ticks = 0; Marker = 'provider-marker'; Dispatches = 1 }
            @{ Case = 'expired'; Minutes = -1; Ticks = 0; Marker = 'provider-marker'; Dispatches = 1 }
        ) {
            $null = Set-M365Cache -CacheKey $key -BrokerTTLMinutes 60 -Value ([pscustomobject]@{
                Token = 'cached-marker'
                ExpiresOn = $clock.NowUtc.AddMinutes($Minutes).AddTicks($Ticks)
            })

            (Get-M365AdminAccessToken -TokenType GraphAT -Scenario main).Token | Should -BeExactly $Marker
            Should -Invoke Invoke-RestMethod -Exactly -Times $Dispatches
        }

        It 'expires and prunes data after 15 elapsed minutes across <Case>' -Skip:(-not $IsLinux) -ForEach @(
            @{ Case = 'spring forward'; Start = '2026-03-08T06:55:00Z' }
            @{ Case = 'fall back'; Start = '2026-11-01T05:55:00Z' }
        ) {
            $clock.NowUtc = [datetimeoffset]::Parse($Start).UtcDateTime
            $deadline = $clock.NowUtc.AddMinutes(15)
            $null = Set-M365Cache -CacheKey lookup -Value 'data'
            $null = Set-M365Cache -CacheKey prune -Value 'data'

            $clock.NowUtc = $deadline.AddTicks(-1)
            (Get-M365Cache -CacheKey lookup).Value | Should -BeExactly 'data'
            $clock.NowUtc = $deadline
            Get-M365Cache -CacheKey lookup | Should -BeNullOrEmpty
            $script:m365CacheStore.ContainsKey('fixture::lookup') | Should -BeFalse
            $entry = Set-M365Cache -CacheKey trigger -Value 'new'
            $script:m365CacheStore.ContainsKey('fixture::prune') | Should -BeFalse
            $entry.CachedAt.Kind | Should -Be ([DateTimeKind]::Utc)
            $entry.NotValidAfter.Kind | Should -Be ([DateTimeKind]::Utc)
            $script:m365CacheNextPruneAt.Kind | Should -Be ([DateTimeKind]::Utc)
            $script:m365CacheNextPruneAt | Should -Be $deadline.AddMinutes(1)
        }

        It 'respects the UTC <Case> cutoff through the repeated New York hour' -Skip:(-not $IsLinux) -ForEach @(
            @{ Case = 'known'; Lifetime = 60 }
            @{ Case = 'fallback'; Lifetime = 45 }
        ) {
            $clock.NowUtc = [datetime]::new(2040, 11, 4, 5, 30, 0, [DateTimeKind]::Utc)
            $expectedExpiry = $clock.NowUtc.AddMinutes($Lifetime)
            $provider.ExpiresOnUtc = if ($Case -eq 'known') { $expectedExpiry }
            $first = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            $first.ExpiresOn.ToUniversalTime() | Should -Be $expectedExpiry

            $clock.NowUtc = $expectedExpiry.AddMinutes(-5).AddTicks(-1)
            $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
            $clock.NowUtc = $clock.NowUtc.AddTicks(1)
            $script:m365CacheStore[$slot].NotValidAfter | Should -Be $clock.NowUtc
            # Keep the store entry available to exercise the independent broker cutoff.
            $script:m365CacheStore[$slot].NotValidAfter = $clock.NowUtc.AddMinutes(1)
            $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
        }

        It 'leaves no previous entry after a forced response too short to cache' {
            $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            $script:m365CacheStore.ContainsKey($slot) | Should -BeTrue
            $provider.ExpiresOnUtc = $clock.NowUtc.AddMinutes(3)
            $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -Force
            $script:m365CacheStore.ContainsKey($slot) | Should -BeFalse
            $null = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            Should -Invoke Invoke-RestMethod -Exactly -Times 3
        }

        It 'rejects connection drift even when the response cannot be cached' {
            $provider.ExpiresOnUtc = $clock.NowUtc.AddMinutes(3)
            Mock Set-M365PortalConnectionFreshness { $script:m365PortalConnection.TenantId = 'replacement' }
            { Get-M365AdminAccessToken -TokenType GraphAT -Scenario main } |
                Should -Throw -ErrorId 'M365CacheReadConnectionChanged*'
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
            $script:m365CacheStore.Count | Should -Be 0
        }

        It 'preserves the unknown expiry fallback and Force' {
            $provider.ExpiresOnUtc = $null
            $result = Get-M365AdminAccessToken -TokenType GraphAT -Scenario main
            $result.ExpiresOn.Kind | Should -Be ([DateTimeKind]::Local)
            $result.ExpiresOn.ToUniversalTime() | Should -Be $clock.NowUtc.AddMinutes(45)
            $script:m365CacheStore[$slot].NotValidAfter.ToUniversalTime() | Should -Be $clock.NowUtc.AddMinutes(40)
            $script:m365PortalSession.PSObject.Properties['M365TokenMetadata'] | Should -BeNullOrEmpty

            $clock.NowUtc = $clock.NowUtc.AddMinutes(1)
            (Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -Force).ExpiresOn.ToUniversalTime() |
                Should -Be $clock.NowUtc.AddMinutes(45)
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
        }
    }
}
