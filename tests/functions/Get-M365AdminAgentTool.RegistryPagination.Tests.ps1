InModuleScope M365Internals {
    Describe 'Get-M365AdminAgentTool Registry pagination' {
        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            $script:registryUri = 'https://admin.cloud.microsoft/admin/api/agentssettings/agenttools/rows?type=Plugin&pageSize=500'
            $script:syntheticCursor = 'opaque+/= %&?#'
            $script:secondPageUri = "$script:registryUri&continuationToken=opaque%2B%2F%3D%20%25%26%3F%23"
            $script:otherPageUri = "$script:registryUri&continuationToken=another-cursor"
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                switch -CaseSensitive ([string]$Uri) {
                    $script:registryUri {
                        [pscustomobject]@{
                            tools = @([pscustomobject]@{ FixtureLabel = 'First page' })
                            nextLink = $script:syntheticCursor
                            tokenExpirationDate = '2030-01-01T00:00:00Z'
                        }
                    }
                    $script:secondPageUri {
                        [pscustomobject]@{
                            tools = @([pscustomobject]@{ FixtureLabel = 'Second page' })
                            nextLink = $null
                            tokenExpirationDate = $null
                        }
                    }
                    $script:otherPageUri {
                        [pscustomobject]@{
                            tools = @([pscustomobject]@{ FixtureLabel = 'Another page' })
                            nextLink = $null
                            tokenExpirationDate = $null
                        }
                    }
                    default { throw 'Unexpected synthetic Registry URI.' }
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'passes the opaque first-page value on the fixed Registry route and preserves terminal output' {
            $first = Get-M365AdminAgentTool Registry
            $first.tools[0].FixtureLabel | Should -BeExactly 'First page'
            $first.nextLink | Should -BeExactly $script:syntheticCursor
            $first.tokenExpirationDate | Should -BeOfType ([string])
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly

            $second = Get-M365AdminAgentTool -Name Registry -ContinuationToken $first.nextLink -Raw
            $json = Get-M365AdminAgentTool -Name Registry -ContinuationToken $first.nextLink -RawJson | ConvertFrom-Json
            foreach ($page in $second, $json) {
                $page.tools.GetType().IsArray | Should -BeTrue
                $page.tools[0].FixtureLabel | Should -BeExactly 'Second page'
                $page.PSObject.Properties.Name | Should -Contain 'nextLink'
                $page.PSObject.Properties.Name | Should -Contain 'tokenExpirationDate'
                ($null -eq $page.nextLink) | Should -BeTrue
                ($null -eq $page.tokenExpirationDate) | Should -BeTrue
            }

            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq $script:secondPageUri -and $Method -eq 'Get' -and
                $Headers['x-adminapp-request'] -ceq '/agents/tools/all/plugins' -and $null -eq $Body
            }
        }

        It 'isolates first and later page caches and refreshes only the requested page with Force' {
            $null = Get-M365AdminAgentTool Registry
            $null = Get-M365AdminAgentTool -Name Registry -ContinuationToken $script:syntheticCursor
            $null = Get-M365AdminAgentTool -Name Registry -ContinuationToken 'another-cursor'
            $null = Get-M365AdminAgentTool -Name Registry -ContinuationToken $script:syntheticCursor -Force

            (Get-M365AdminAgentTool Registry).tools[0].FixtureLabel | Should -BeExactly 'First page'
            (Get-M365AdminAgentTool -Name Registry -ContinuationToken 'another-cursor').tools[0].FixtureLabel | Should -BeExactly 'Another page'
            Should -Invoke Invoke-M365PortalRequest -Times 4 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly -ParameterFilter { $Uri -ceq $script:secondPageUri }

            $keys = @($script:m365CacheStore.Keys)
            $keys.Count | Should -Be 3
            $keys | Should -Contain 'synthetic-tenant::M365AdminAgentTool:Registry'
            @($keys | Where-Object { $_ -cmatch '^synthetic-tenant::M365AdminAgentTool:Registry:Page:[A-F0-9]{64}$' }).Count | Should -Be 2
        }

        It 'rejects tokens for <View> without opening a connection' -ForEach @(
            @{ View = 'All' }
            @{ View = 'PendingRequests' }
            @{ View = 'RegistryCounts' }
        ) {
            { Get-M365AdminAgentTool -Name $View -ContinuationToken 'synthetic' } | Should -Throw '*only for the Registry view*'
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }

        It 'rejects a whitespace-only cursor before opening a connection' {
            { Get-M365AdminAgentTool -Name Registry -ContinuationToken ' ' } | Should -Throw
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
        }
    }
}
