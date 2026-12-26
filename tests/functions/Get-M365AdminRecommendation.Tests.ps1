InModuleScope M365Internals {
    Describe 'Get-M365AdminRecommendation transport' {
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

        It 'streams typed rows and preserves <payloadJson> on fresh and cached reads' -ForEach @(
            @{ payloadJson = '[]' }
            @{ payloadJson = '[{"Id":1}]' }
            @{ payloadJson = '[{"Id":1},{"Id":2}]' }
        ) {
            $json = @(Get-M365AdminRecommendation -Force -RawJson)
            $json.Count | Should -Be 1
            $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
            ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $payloadJson
            Get-M365AdminRecommendation -RawJson | Should -BeExactly $json[0]

            foreach ($rawMode in $false, $true) {
                $rows = @(Get-M365AdminRecommendation -Raw:$rawMode)
                ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly $payloadJson
                foreach ($row in $rows) {
                    $row.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Recommendation.M365'
                }
            }

            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1 -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/recommendations/m365' -and
                $Headers['x-adminapp-request'] -ceq '/homepage' -and $Method -eq 'Get' -and $PreserveJsonArray
            }
        }

        It 'keeps the <view> envelope and its nested array intact' -ForEach @(
            @{ view = 'M365Alerts'; payloadJson = '{"value":[],"count":0}' }
            @{ view = 'M365Suggestions'; payloadJson = '{"value":[{"Id":1}],"count":1}' }
        ) {
            foreach ($rawMode in $false, $true) {
                $rows = @(Get-M365AdminRecommendation -Name $view -Raw:$rawMode)
                $rows.Count | Should -Be 1
                $rows[0].PSObject.TypeNames[0] | Should -BeExactly "M365Admin.Recommendation.$view"
                ConvertTo-Json -InputObject $rows[0] -Compress | Should -BeExactly $payloadJson
            }

            $json = Get-M365AdminRecommendation -Name $view -RawJson
            $decoded = ConvertFrom-Json -InputObject $json -NoEnumerate
            ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $payloadJson
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
        }
    }
}
