InModuleScope M365Internals {
    Describe 'Portal request HTML shell recovery' {
        BeforeEach {
            $fixture = @{}
            $fixture.OriginalSession = $script:m365PortalSession
            $fixture.OriginalCache = $script:m365CacheStore
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings { }
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-M365PortalPostLandingBootstrap { }

            $fixture.Shell = [pscustomobject]@{
                StatusCode = 200
                Content = '<html>synthetic-shell-marker</html>'
                Headers = @{ 'Content-Type' = 'text/html' }
            }
            $fixture.Json = [pscustomobject]@{
                StatusCode = 200
                Content = '{"value":42}'
                Headers = @{ 'Content-Type' = 'application/json' }
            }
            $responses = [System.Collections.Generic.Queue[object]]::new()
            Mock Invoke-WebRequest { $responses.Dequeue() }
        }

        AfterEach {
            $script:m365PortalSession = $fixture.OriginalSession
            $script:m365CacheStore = $fixture.OriginalCache
        }

        It 'leaves the cache empty after two shells and fetches fresh JSON on the next call' {
            $responses.Enqueue($fixture.Shell)
            $responses.Enqueue($fixture.Shell)
            $responses.Enqueue($fixture.Json)
            $request = @{ Path = '/admin/api/example?synthetic-query'; CacheKey = 'shell-retry' }

            { Get-M365AdminPortalData @request } | Should -Throw 'Failed to retrieve M365 admin portal data for the requested endpoint. No HTTP status was available.'
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 1
            Get-M365Cache -CacheKey $request.CacheKey | Should -BeNullOrEmpty

            (Get-M365AdminPortalData @request).value | Should -Be 42
            Should -Invoke Invoke-WebRequest -Exactly -Times 3
            (Get-M365Cache -CacheKey $request.CacheKey).Value.value | Should -Be 42
        }

        It 'parses JSON returned by the recovery attempt' {
            $responses.Enqueue($fixture.Shell)
            $responses.Enqueue($fixture.Json)
            (Invoke-M365PortalRequest -Path '/admin/api/example').value | Should -Be 42
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 1
        }

        It 'returns the original raw shell to a bootstrap probe' {
            $responses.Enqueue($fixture.Shell)
            $actual = Invoke-M365PortalRequest -Path '/admin/api/example' -RawResponse -SkipConnectionRefresh -SkipAutoHeal
            [object]::ReferenceEquals($actual, $fixture.Shell) | Should -BeTrue
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
        }

        It 'reports a safe shell error when parsed requests skip recovery' {
            $responses.Enqueue($fixture.Shell)
            { Invoke-M365PortalRequest -Path '/admin/api/example?synthetic-query' -SkipAutoHeal } |
                Should -Throw 'Portal request failed (Get). Received the admin HTML shell instead of the expected payload.'
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
        }
    }
}
