InModuleScope M365Internals {
    Describe 'Get-M365AdminIntuneDevice' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                $script:intuneWebRequest = @{} + $PesterBoundParameters
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $script:intuneFixtureJson
                }
            }
            $script:intuneFixtureJson = '[{"DisplayName":"Synthetic device","OperatingSystem":"Windows","ComplianceState":null,"UserPrincipalName":"synthetic@example.invalid","LastSyncDateTime":"2026-01-01T10:00:00+02:00","ManagementType":2,"SupportsFactoryReset":false,"Extra":{"Flag":true}}]'
        }

        AfterEach {
            Clear-M365Cache -CacheKey 'M365AdminIntuneDevice:List'
            $script:m365PortalSession = $null
            $script:intuneWebRequest = $null
            $script:intuneFixtureJson = $null
        }

        It 'sends a bodyless GET and projects only the default summary fields' {
            $device = Get-M365AdminIntuneDevice

            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $script:intuneWebRequest.Uri | Should -BeExactly 'https://admin.cloud.microsoft/admin/api/Intune/devices'
            $script:intuneWebRequest.Method | Should -Be 'Get'
            $script:intuneWebRequest.ContainsKey('Body') | Should -BeFalse
            $script:intuneWebRequest.ContainsKey('ContentType') | Should -BeFalse
            ($device.PSObject.Properties.Name -join ',') | Should -BeExactly 'DisplayName,OperatingSystem,ComplianceState'
            $device.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.IntuneDevice'
            $device.DisplayName | Should -BeExactly 'Synthetic device'
            $device.OperatingSystem | Should -BeExactly 'Windows'
            $device.ComplianceState | Should -BeNullOrEmpty
        }

        It 'preserves the provider record in Raw output' {
            $device = Get-M365AdminIntuneDevice -Raw
            $device.UserPrincipalName | Should -BeExactly 'synthetic@example.invalid'
            $device.LastSyncDateTime | Should -BeExactly '2026-01-01T10:00:00+02:00'
            $device.ManagementType | Should -Be 2
            $device.SupportsFactoryReset | Should -BeFalse
            $device.Extra.Flag | Should -BeTrue
            $device.Contains('ComplianceState') | Should -BeTrue
        }

        It 'preserves case-distinct provider keys in fresh and cached output' {
            $script:intuneFixtureJson = '[{"Id":"canonical","id":"alternate","displayName":"alternate name","DisplayName":"canonical name","OperatingSystem":"Windows","operatingSystem":"alternate OS","complianceState":"alternate state","ComplianceState":null,"Extra":{"Key":1,"key":2}}]'

            $raw = Get-M365AdminIntuneDevice -Raw
            $raw['Id'] | Should -BeExactly 'canonical'
            $raw['id'] | Should -BeExactly 'alternate'
            $raw['Id'] = 'changed by caller'

            $cachedRaw = Get-M365AdminIntuneDevice -Raw
            $cachedRaw['Id'] | Should -BeExactly 'canonical'
            $cachedRaw['id'] | Should -BeExactly 'alternate'

            $expected = ConvertFrom-Json -InputObject $script:intuneFixtureJson -AsHashtable -NoEnumerate
            $expectedJson = ConvertTo-Json -InputObject $expected -Depth 30
            (Get-M365AdminIntuneDevice -RawJson) | Should -BeExactly $expectedJson

            $summary = Get-M365AdminIntuneDevice
            ($summary.PSObject.Properties.Name -join ',') | Should -BeExactly 'DisplayName,OperatingSystem,ComplianceState'
            $summary.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.IntuneDevice'
            $summary.DisplayName | Should -BeExactly 'canonical name'
            $summary.OperatingSystem | Should -BeExactly 'Windows'
            ($null -eq $summary.ComplianceState) | Should -BeTrue
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly

            (Get-M365AdminIntuneDevice -RawJson -Force) | Should -BeExactly $expectedJson
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'preserves the top-level JSON array and fields for <Count> devices' -TestCases @(
            @{ Count = 0 }
            @{ Count = 1 }
            @{ Count = 2 }
        ) {
            param($Count)

            $fixture = ConvertFrom-Json -InputObject $script:intuneFixtureJson -NoEnumerate -DateKind String
            $expected = ConvertTo-Json -InputObject ($fixture * $Count) -Depth 30
            $script:intuneFixtureJson = $expected
            $result = Get-M365AdminIntuneDevice -RawJson
            $result | Should -BeExactly $expected

            $parsed = ConvertFrom-Json -InputObject $result -NoEnumerate -DateKind String
            ($parsed -is [array]) | Should -BeTrue
            $parsed.Count | Should -Be $Count
            @(Get-M365AdminIntuneDevice -Raw).Count | Should -Be $Count
            @(Get-M365AdminIntuneDevice).Count | Should -Be $Count
        }

        It 'fails on an unexpected response without returning payload data' -TestCases @(
            @{ Response = '{"value":[]}'; Message = '*expected JSON array*' }
            @{ Response = '<html></html>'; Message = '*invalid JSON*' }
        ) {
            param($Response, $Message)

            $script:intuneFixtureJson = $Response
            { Get-M365AdminIntuneDevice -RawJson } | Should -Throw $Message
        }
    }
}
