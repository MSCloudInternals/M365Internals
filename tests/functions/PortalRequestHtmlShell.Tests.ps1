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

        It 'rejects malformed declared JSON without caching it and retries on the next read' {
            $responses.Enqueue([pscustomobject]@{
                StatusCode = 200
                Content = '{"canary":'
                Headers = @{ 'Content-Type' = 'application/vnd.test+json; charset=utf-8' }
            })
            $responses.Enqueue($fixture.Json)
            $request = @{ Path = '/admin/api/example'; CacheKey = 'invalid-json' }

            { Get-M365AdminPortalData @request } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            Get-M365Cache -CacheKey $request.CacheKey | Should -BeNullOrEmpty
            (Get-M365AdminPortalData @request).value | Should -Be 42
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
        }

        It 'decodes and caches valid JSON nested beyond depth 64' {
            $depth = 70
            $json = ('{"child":' * $depth) + '{"value":42}' + ('}' * $depth)
            $responses.Enqueue([pscustomobject]@{
                StatusCode = 200
                Content = $json
                Headers = @{ 'Content-Type' = 'application/json' }
            })
            $request = @{ Path = '/admin/api/example'; CacheKey = 'deep-json' }

            foreach ($read in 1..2) {
                $node = Get-M365AdminPortalData @request
                for ($level = 0; $level -lt $depth; $level++) {
                    $node = $node.child
                }
                $node.value | Should -Be 42
            }
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }

        It 'keeps text and JSON string values cacheable' -ForEach @(
            @{ MediaType = 'text/plain'; Content = '{"canary":'; Expected = '{"canary":' }
            @{ MediaType = 'text/plain; profile=json'; Content = '{"canary":'; Expected = '{"canary":' }
            @{ MediaType = 'application/json'; Content = '"string value"'; Expected = 'string value' }
        ) {
            $responses.Enqueue([pscustomobject]@{
                StatusCode = 200
                Content = $Content
                Headers = @{ 'Content-Type' = $MediaType }
            })
            $request = @{ Path = '/admin/api/example'; CacheKey = 'string-result' }

            Get-M365AdminPortalData @request | Should -BeExactly $Expected
            Get-M365AdminPortalData @request | Should -BeExactly $Expected
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }

        It 'does not cache a blank declared JSON response' {
            $responses.Enqueue([pscustomobject]@{
                StatusCode = 200
                Content = '  '
                Headers = @{ 'Content-Type' = 'application/json' }
            })
            $responses.Enqueue($fixture.Json)
            $request = @{ Path = '/admin/api/example'; CacheKey = 'blank-json' }

            Get-M365AdminPortalData @request | Should -BeNullOrEmpty
            Get-M365Cache -CacheKey $request.CacheKey | Should -BeNullOrEmpty
            (Get-M365AdminPortalData @request).value | Should -Be 42
        }

        It 'returns a malformed JSON body unchanged in raw response mode' {
            $original = [pscustomobject]@{
                StatusCode = 200
                Content = '{"canary":'
                Headers = @{ 'Content-Type' = 'application/json' }
            }
            $responses.Enqueue($original)

            $actual = Invoke-M365PortalRequest -Path '/admin/api/example' -RawResponse -SkipAutoHeal
            [object]::ReferenceEquals($actual, $original) | Should -BeTrue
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
