Describe 'Get-M365AdminFeature' {
    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Get-M365Cache {}
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Set-M365Cache {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            [pscustomobject]@{
                EnableAXReqAgents = 'false'
                Rules = [pscustomobject]@{ AllowedScheduledActions = @() }
                FutureField = 'fixture'
            }
        }
    }

    It 'preserves the Agent 365 payload in <Mode> mode using one GET' -ForEach @(
        @{ Mode = 'default'; Options = @{}; ClearCount = 0 }
        @{ Mode = 'raw'; Options = @{ Raw = $true }; ClearCount = 0 }
        @{ Mode = 'JSON'; Options = @{ RawJson = $true; Force = $true }; ClearCount = 1 }
    ) {
        $result = Get-M365AdminFeature -Name agent365config @Options
        if ($Options.RawJson) {
            $result = $result | ConvertFrom-Json
        }
        if ($Mode -eq 'default') {
            $result.PSObject.TypeNames | Should -Contain 'M365Admin.Feature.Agent365Config'
            $result.ItemName | Should -BeExactly 'Agent365Config'
            $result = $result.RawData
        }

        $result.PSObject.Properties.Name | Should -HaveCount 3
        $result.EnableAXReqAgents | Should -BeOfType ([string])
        $result.EnableAXReqAgents | Should -BeExactly 'false'
        ($result.Rules.AllowedScheduledActions -is [array]) | Should -BeTrue
        $result.Rules.AllowedScheduledActions | Should -HaveCount 0
        $result.FutureField | Should -BeExactly 'fixture'

        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri -ceq 'https://admin.cloud.microsoft/admin/api/features/agent365/config' -and
            $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
        }
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $CacheKey -ceq 'M365AdminFeature:Agent365Config'
        }
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times $ClearCount -Exactly -ParameterFilter {
            $CacheKey -ceq 'M365AdminFeature:Agent365Config'
        }
    }

    It 'reuses the isolated cached response without issuing a request' {
        Mock -ModuleName M365Internals Get-M365Cache {
            [pscustomobject]@{
                NotValidAfter = (Get-Date).ToUniversalTime().AddMinutes(5)
                Value = [pscustomobject]@{ EnableAXReqAgents = 'true' }
            }
        } -ParameterFilter { $CacheKey -ceq 'M365AdminFeature:Agent365Config' }

        $result = Get-M365AdminFeature -Name Agent365Config -Raw

        $result.EnableAXReqAgents | Should -BeExactly 'true'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'keeps the existing <Selector> endpoint and cache key' -ForEach @(
        @{ Selector = 'default'; Options = @{}; Key = 'All'; Leaf = 'all' }
        @{ Selector = 'All'; Options = @{ All = $true }; Key = 'All'; Leaf = 'all' }
        @{ Selector = 'Config'; Options = @{ Config = $true }; Key = 'Config'; Leaf = 'config' }
        @{ Selector = 'InitialLoad'; Options = @{ InitialLoad = $true }; Key = 'InitialLoad'; Leaf = 'initialload' }
        @{ Selector = 'AdminContentCdnImagePath'; Options = @{ AdminContentCdnImagePath = $true }; Key = 'AdminContentCdnImagePath'; Leaf = 'admincontentcdnimagepath' }
    ) {
        $result = Get-M365AdminFeature @Options

        $result.ItemName | Should -BeExactly $Key
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri -ceq "https://admin.cloud.microsoft/admin/api/features/$Leaf" -and $Method -eq 'Get'
        }
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $CacheKey -ceq "M365AdminFeature:$Key"
        }
    }

    It 'rejects unknown names and combinations with legacy selectors before making a request' {
        { Get-M365AdminFeature -Name All } | Should -Throw
        { Get-M365AdminFeature -Name Agent365Config -All } | Should -Throw
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 0 -Exactly
    }
}
