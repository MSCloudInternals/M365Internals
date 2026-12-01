InModuleScope M365Internals {
    Describe 'Get-M365AdminAgentTool connector counts' {
        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            $script:connectorCountUri = 'https://admin.cloud.microsoft/admin/api/agentssettings/connectors/count'
            $script:powerPlatformCountUri = "$($script:connectorCountUri)?powerPlatformOnly=true"
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { throw 'Unexpected synthetic connector count request.' }
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ count = 23 }
            } -ParameterFilter {
                $Uri -ceq $script:connectorCountUri -and $Method -eq 'Get' -and $null -eq $Body -and
                $Headers['x-adminapp-request'] -ceq '/agents/tools/all/plugins'
            }
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ count = 0L; powerPlatformUnavailable = $false }
            } -ParameterFilter {
                $Uri -ceq $script:powerPlatformCountUri -and $Method -eq 'Get' -and
                $null -eq $Body -and $null -eq $Headers
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'preserves the filtered response shape in every output mode using one request' {
            $default = Get-M365AdminAgentTool -Name PowerPlatformConnectorCount
            $raw = Get-M365AdminAgentTool -Name PowerPlatformConnectorCount -Raw
            $json = Get-M365AdminAgentTool -Name PowerPlatformConnectorCount -RawJson | ConvertFrom-Json

            foreach ($response in $default, $raw, $json) {
                $response.count | Should -BeOfType ([long])
                $response.count | Should -Be 0
                $response.powerPlatformUnavailable | Should -BeOfType ([bool])
                $response.powerPlatformUnavailable | Should -BeFalse
            }

            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
        }

        It 'keeps legacy and filtered caches independent and refreshes only the filtered count with Force' {
            (Get-M365AdminAgentTool -Name ConnectorCount).count | Should -Be 23
            (Get-M365AdminAgentTool -Name PowerPlatformConnectorCount).count | Should -Be 0

            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ count = 4; powerPlatformUnavailable = $true }
            } -ParameterFilter {
                $Uri -ceq $script:powerPlatformCountUri -and $Method -eq 'Get' -and
                $null -eq $Body -and $null -eq $Headers
            }

            (Get-M365AdminAgentTool -Name PowerPlatformConnectorCount).count | Should -Be 0
            $fresh = Get-M365AdminAgentTool -Name PowerPlatformConnectorCount -Force -RawJson | ConvertFrom-Json
            $fresh.count | Should -Be 4
            $fresh.powerPlatformUnavailable | Should -BeTrue
            (Get-M365AdminAgentTool -Name PowerPlatformConnectorCount).count | Should -Be 4
            (Get-M365AdminAgentTool -Name ConnectorCount).count | Should -Be 23

            Should -Invoke Invoke-M365PortalRequest -Times 3 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter { $Uri -ceq $script:connectorCountUri }
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly -ParameterFilter { $Uri -ceq $script:powerPlatformCountUri }
        }

        It 'rejects a continuation token before opening a connection' {
            { Get-M365AdminAgentTool -Name PowerPlatformConnectorCount -ContinuationToken 'synthetic' } |
                Should -Throw '*only for the Registry and PendingRequests views*'

            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }
    }
}
