InModuleScope M365Internals {
    Describe 'Get-M365AdminAgent RegistryInventory' {
        BeforeAll {
            $inventoryUri = 'https://admin.cloud.microsoft/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=50&sortBy=LastUpdatedDate&sortOrder=Desc&returnIfCacheIsNotReady=true'
            $legacyUri = 'https://admin.cloud.microsoft/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared&limit=200&creatorId=none'
            $fixturePath = Join-Path $PSScriptRoot '../fixtures/agent-registry-inventory/first-page.json'
            $fixture = Get-Content -LiteralPath $fixturePath -Raw | ConvertFrom-Json
        }

        BeforeEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'synthetic-tenant' }
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { throw "Unexpected synthetic request to $Uri" }
            Mock Invoke-M365PortalRequest { $fixture } -ParameterFilter {
                $Uri -ceq $inventoryUri -and $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = $null
        }

        It 'uses the exact fixed query and preserves the whole envelope without following nextLink' {
            $default = Get-M365AdminAgent -Name RegistryInventory
            $raw = Get-M365AdminAgent -Name RegistryInventory -Raw
            $json = Get-M365AdminAgent -Name RegistryInventory -RawJson

            $json | Should -BeOfType ([string])
            foreach ($result in $default, $raw, (ConvertFrom-Json -InputObject $json)) {
                $result.apps.GetType().IsArray | Should -BeTrue
                $result.external3PAgents.GetType().IsArray | Should -BeTrue
                $result.nextLink | Should -BeOfType ([string])
                $result.totalCount | Should -BeOfType ([long])
                ConvertTo-Json -InputObject $result -Compress | Should -BeExactly (ConvertTo-Json -InputObject $fixture -Compress)
            }

            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
        }

        It 'refreshes RegistryInventory independently of the legacy Agents selector' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ value = @('legacy') } } -ParameterFilter {
                $Uri -ceq $legacyUri
            }

            (Get-M365AdminAgent -Name Agents).value[0] | Should -Be 'legacy'
            (Get-M365AdminAgent -Name RegistryInventory).totalCount | Should -Be 73

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ totalCount = 74 } } -ParameterFilter {
                $Uri -ceq $inventoryUri -and $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
            }

            (Get-M365AdminAgent -Name RegistryInventory).totalCount | Should -Be 73
            $fresh = Get-M365AdminAgent -Name RegistryInventory -Force -RawJson | ConvertFrom-Json
            $fresh.totalCount | Should -Be 74
            (Get-M365AdminAgent -Name RegistryInventory).totalCount | Should -Be 74
            (Get-M365AdminAgent -Name Agents).value[0] | Should -Be 'legacy'
            Should -Invoke Invoke-M365PortalRequest -Times 3 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter { $Uri -ceq $legacyUri }
        }
    }
}
