InModuleScope M365Internals {
    Describe 'Get-M365AdminAgentTool PendingRequests pagination' {
        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            $script:requestsCursor = "opaque+/= %0A&?# `"`u{96EA}`""
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                $token = $Body.nextPageToken
                if ($null -eq $token) {
                    [pscustomobject]@{ titles = @('first'); nextPageToken = $script:requestsCursor }
                }
                elseif ($token -ceq $script:requestsCursor) {
                    [pscustomobject]@{ titles = @('second'); nextPageToken = 'third-page' }
                }
                elseif ($token -ceq 'third-page') {
                    [pscustomobject]@{ titles = @('third'); nextPageToken = $null }
                }
                else {
                    throw 'Synthetic Requests page failure.'
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'reads one page per call and hands off opaque cursors without modification' {
            $first = Get-M365AdminAgentTool PendingRequests
            $first.nextPageToken | Should -BeExactly $script:requestsCursor
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            $second = Get-M365AdminAgentTool PendingRequests -ContinuationToken $first.nextPageToken -Raw
            $second.titles[0] | Should -BeExactly 'second'
            $second.nextPageToken | Should -BeExactly 'third-page'
            $third = Get-M365AdminAgentTool PendingRequests -ContinuationToken $second.nextPageToken -RawJson | ConvertFrom-Json
            $third.titles[0] | Should -BeExactly 'third'
            $third.PSObject.Properties.Name | Should -Contain 'nextPageToken'
            ($null -eq $third.nextPageToken) | Should -BeTrue

            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3 -ParameterFilter {
                $Method -eq 'Post' -and
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/agentssettings/titles/requests/pending/list' -and
                $Headers['x-adminapp-request'] -ceq '/agents/tools/requests' -and
                $Body.pageSize -eq 500 -and $Body.searchText -ceq '' -and $Body.Count -eq 3
            }
        }

        It 'isolates page caches and refreshes only the requested page' {
            $first = Get-M365AdminAgentTool PendingRequests
            $null = Get-M365AdminAgentTool PendingRequests -ContinuationToken $first.nextPageToken
            $null = Get-M365AdminAgentTool PendingRequests -ContinuationToken $first.nextPageToken -Force
            (Get-M365AdminAgentTool PendingRequests).titles[0] | Should -BeExactly 'first'
            (Get-M365AdminAgentTool PendingRequests -ContinuationToken $first.nextPageToken).titles[0] | Should -BeExactly 'second'
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3
            $script:m365CacheStore.Keys | Should -Contain 'synthetic-tenant::M365AdminAgentTool:PendingRequests'
            @($script:m365CacheStore.Keys -cmatch '^synthetic-tenant::M365AdminAgentTool:PendingRequests:Page:[A-F0-9]{64}$').Count | Should -Be 1
        }

        It 'does not follow a repeated or malformed response cursor' -ForEach @(
            @{ ReturnedCursor = 'repeated' }
            @{ ReturnedCursor = 123 }
        ) {
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ titles = @('synthetic'); nextPageToken = $ReturnedCursor }
            }

            $result = Get-M365AdminAgentTool PendingRequests -ContinuationToken 'repeated'
            $result.nextPageToken | Should -Be $ReturnedCursor
            $result.nextPageToken.GetType() | Should -Be $ReturnedCursor.GetType()
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
        }

        It 'rejects a blank cursor before connecting' {
            { Get-M365AdminAgentTool PendingRequests -ContinuationToken ' ' } | Should -Throw
            Should -Invoke Update-M365PortalConnectionSettings -Exactly -Times 0
        }

        It 'surfaces continuation failures and does not cache them or restart at page one' {
            foreach ($attempt in 1..2) {
                { Get-M365AdminAgentTool PendingRequests -ContinuationToken 'failing' } |
                    Should -Throw '*Failed to retrieve M365 admin portal data*'
            }

            $script:m365CacheStore.Count | Should -Be 0
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter {
                $Body.nextPageToken -ceq 'failing'
            }
        }
    }
}
