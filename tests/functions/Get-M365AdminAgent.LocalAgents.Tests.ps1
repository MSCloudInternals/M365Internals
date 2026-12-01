InModuleScope M365Internals {
    Describe 'Get-M365AdminAgent Frontier Local agents' {
        BeforeDiscovery {
            $sources = @(
                @{ Name = 'LocalDefenderRuntimeProtectionAgents'; Source = 'DefenderRuntimeProtection'; Fixture = 'defender.json'; Count = 1 }
                @{ Name = 'LocalVsCodeAgents'; Source = 'vsCode'; Fixture = 'vscode.json'; Count = 0 }
                @{ Name = 'LocalAppControlAgents'; Source = 'appControl'; Fixture = 'app-control.json'; Count = 2 }
            )
        }

        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { throw "Unexpected synthetic request to $Uri" }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'reads only <Source> and preserves its envelope in every output mode' -ForEach $sources {
            $expectedUri = "https://admin.cloud.microsoft/admin/api/agenticapps/shadowAgents/$Source/agents"
            $fixturePath = Join-Path $PSScriptRoot "../fixtures/agent-frontier-local/$Fixture"
            $expected = Get-Content -LiteralPath $fixturePath -Raw | ConvertFrom-Json
            Mock Invoke-M365PortalRequest { $expected } -ParameterFilter {
                $Uri -ceq $expectedUri -and $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
            }

            $default = Get-M365AdminAgent -Name $Name -Force
            $raw = Get-M365AdminAgent -Name $Name -Raw
            $json = Get-M365AdminAgent -Name $Name -RawJson

            $json | Should -BeOfType ([string])
            foreach ($result in $default, $raw, (ConvertFrom-Json -InputObject $json)) {
                $result.agents.GetType().IsArray | Should -BeTrue
                $result.agents.Count | Should -Be $Count
                ConvertTo-Json -InputObject $result -Compress | Should -BeExactly (ConvertTo-Json -InputObject $expected -Compress)
            }

            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
        }

        It 'refreshes only the requested cache and keeps the legacy ShadowAgents array independent' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ agents = @('defender') } } -ParameterFilter { $Uri -clike '*/DefenderRuntimeProtection/agents' }
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ agents = @('vscode') } } -ParameterFilter { $Uri -clike '*/vsCode/agents' }
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ agents = @('app-control') } } -ParameterFilter { $Uri -clike '*/appControl/agents' }
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Name = 'Synthetic legacy agent' } } -ParameterFilter { $Uri -clike '*/getShadowAgents' }

            $legacyJson = Get-M365AdminAgent -Name ShadowAgents -RawJson
            (Get-M365AdminAgent -Name LocalDefenderRuntimeProtectionAgents).agents[0] | Should -Be 'defender'
            (Get-M365AdminAgent -Name LocalVsCodeAgents).agents[0] | Should -Be 'vscode'
            (Get-M365AdminAgent -Name LocalAppControlAgents).agents[0] | Should -Be 'app-control'

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ agents = @('refreshed') } } -ParameterFilter { $Uri -clike '*/vsCode/agents' }
            (Get-M365AdminAgent -Name LocalVsCodeAgents).agents[0] | Should -Be 'vscode'
            $fresh = Get-M365AdminAgent -Name LocalVsCodeAgents -Force -RawJson | ConvertFrom-Json
            $fresh.agents[0] | Should -Be 'refreshed'
            (Get-M365AdminAgent -Name LocalVsCodeAgents).agents[0] | Should -Be 'refreshed'
            (Get-M365AdminAgent -Name LocalDefenderRuntimeProtectionAgents).agents[0] | Should -Be 'defender'
            (Get-M365AdminAgent -Name LocalAppControlAgents).agents[0] | Should -Be 'app-control'
            Get-M365AdminAgent -Name ShadowAgents -RawJson | Should -BeExactly $legacyJson
            $legacy = ConvertFrom-Json -InputObject $legacyJson -NoEnumerate
            $legacy.GetType().IsArray | Should -BeTrue
            $legacy[0].Name | Should -Be 'Synthetic legacy agent'
            Should -Invoke Invoke-M365PortalRequest -Times 5 -Exactly
        }

        It 'propagates a <Source> failure and fetches again on the next call' -ForEach $sources {
            $expectedUri = "https://admin.cloud.microsoft/admin/api/agenticapps/shadowAgents/$Source/agents"
            Mock Invoke-M365PortalRequest { throw 'Synthetic inventory failure' } -ParameterFilter { $Uri -ceq $expectedUri }

            { Get-M365AdminAgent -Name $Name -RawJson } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ agents = @() } } -ParameterFilter { $Uri -ceq $expectedUri }
            (Get-M365AdminAgent -Name $Name).agents.Count | Should -Be 0
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
        }
    }
}
