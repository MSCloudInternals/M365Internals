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
            [pscustomobject]@{ tools = @(); nextLink = 'synthetic-next-page' }
        }

        $result = Get-M365AdminAgentTool -Name Registry -Force -RawJson | ConvertFrom-Json

        $result.tools.GetType().IsArray | Should -BeTrue
        $result.tools.Count | Should -Be 0
        $result.nextLink | Should -Be 'synthetic-next-page'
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
