Describe 'Get-M365AdminAgentTool' {
    It 'reads only MCP servers by default' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{} }

        $null = Get-M365AdminAgentTool

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agentssettings/mcpservers'
        }
    }

    It 'uses the observed Plugins query and preserves the registry envelope and opaque continuation' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                tools = @([pscustomobject]@{ fixtureLabel = 'Synthetic plugin' })
                nextLink = 'synthetic-registry-cursor+/='
                tokenExpirationDate = 1893456000000L
            }
        }

        $result = Get-M365AdminAgentTool -Name Registry -Force -RawJson | ConvertFrom-Json

        $result.tools.GetType().IsArray | Should -BeTrue
        $result.tools.Count | Should -Be 1
        $result.tools[0].fixtureLabel | Should -Be 'Synthetic plugin'
        $result.nextLink | Should -BeExactly 'synthetic-registry-cursor+/='
        $result.tokenExpirationDate | Should -BeOfType ([long])
        $result.tokenExpirationDate | Should -Be 1893456000000L
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/agentssettings/agenttools/rows?type=Plugin&pageSize=500' -and
            $Headers['x-adminapp-request'] -eq '/agents/tools/all/plugins' -and
            $CacheKey -eq 'M365AdminAgentTool:Registry' -and $Force
        }
    }

    It 'reads only the registry counts when explicitly selected' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{ SyntheticCount = 1 } }

        $result = Get-M365AdminAgentTool -Name RegistryCounts -Raw

        $result.SyntheticCount | Should -Be 1
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agentssettings/agenttools/counts' -and
            $CacheKey -eq 'M365AdminAgentTool:RegistryCounts'
        }
    }

    It 'reads only the first pending requests page with the native request body' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ titles = @(); nextPageToken = $null }
        }

        $result = Get-M365AdminAgentTool -Name PendingRequests -Force -RawJson | ConvertFrom-Json

        $result.titles.Count | Should -Be 0
        $result.PSObject.Properties.Name | Should -Contain 'nextPageToken'
        $result.nextPageToken | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agentssettings/titles/requests/pending/list' -and
            $Method -eq 'Post' -and $CacheKey -eq 'M365AdminAgentTool:PendingRequests' -and
            $Headers['x-adminapp-request'] -eq '/agents/tools/requests' -and $Force -and
            $Body.Count -eq 3 -and $Body.pageSize -eq 500 -and $Body.searchText -ceq '' -and
            $Body.ContainsKey('nextPageToken') -and $null -eq $Body.nextPageToken
        }
    }

    It 'preserves a synthetic populated Requests page and opaque token with <OutputMode>' -ForEach @(
        @{ OutputMode = 'default'; OutputArguments = @{} }
        @{ OutputMode = 'raw'; OutputArguments = @{ Raw = $true } }
        @{ OutputMode = 'raw JSON'; OutputArguments = @{ RawJson = $true } }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                titles = @([pscustomobject]@{ fixtureLabel = 'Synthetic pending request' })
                nextPageToken = 'synthetic-requests-cursor+/='
            }
        }

        $result = Get-M365AdminAgentTool -Name PendingRequests @OutputArguments
        if ($OutputArguments.RawJson) {
            $result = $result | ConvertFrom-Json
        }

        $result.titles.GetType().IsArray | Should -BeTrue
        $result.titles.Count | Should -Be 1
        $result.titles[0].fixtureLabel | Should -Be 'Synthetic pending request'
        $result.nextPageToken | Should -BeExactly 'synthetic-requests-cursor+/='
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $CacheKey -eq 'M365AdminAgentTool:PendingRequests' -and $null -eq $Body.nextPageToken
        }
    }

    It 'reads only the selected <Name> counter and preserves zero' -TestCases @(
        @{ Name = 'PendingRequestCount'; Route = '/admin/api/agentssettings/titles/requests/pending/count' }
        @{ Name = 'ConnectorCount'; Route = '/admin/api/agentssettings/connectors/count' }
    ) {
        param($Name, $Route)

        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{ count = 0 } }

        $result = Get-M365AdminAgentTool -Name $Name -Force -RawJson | ConvertFrom-Json

        $result.count | Should -Be 0
        $expectedCache = "M365AdminAgentTool:$Name"
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq $Route -and $CacheKey -eq $expectedCache -and
            $Headers['x-adminapp-request'] -eq '/agents/tools/all/plugins' -and $Force
        }
    }
}
