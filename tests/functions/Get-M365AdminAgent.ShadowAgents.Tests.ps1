InModuleScope M365Internals {
    Describe 'Get-M365AdminAgent ShadowAgents transport' {
        BeforeEach {
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                ConvertFrom-Json -InputObject $payloadJson -NoEnumerate:$PreserveJsonArray
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
        }

        It 'streams rows and preserves <payloadJson> on fresh and cached reads' -ForEach @(
            @{ payloadJson = '[]' }
            @{ payloadJson = '[{"Id":1}]' }
            @{ payloadJson = '[{"Id":1},{"Id":2}]' }
        ) {
            $json = @(Get-M365AdminAgent -Name ShadowAgents -Force -RawJson)
            $json.Count | Should -Be 1
            $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
            ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $payloadJson
            Get-M365AdminAgent -Name ShadowAgents -RawJson | Should -BeExactly $json[0]

            foreach ($rawMode in $false, $true) {
                $rows = @(Get-M365AdminAgent -Name ShadowAgents -Raw:$rawMode)
                ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly $payloadJson
            }

            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1 -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/agenticapps/getShadowAgents' -and
                $Method -eq 'Get' -and $PreserveJsonArray
            }
        }
    }
}
