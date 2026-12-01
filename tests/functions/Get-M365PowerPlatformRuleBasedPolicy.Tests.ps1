Describe 'Get-M365PowerPlatformRuleBasedPolicy' {
    BeforeEach {
        $accessToken = ConvertTo-SecureString 'synthetic-test-token' -AsPlainText -Force
        $policyId = 'policy:inventory'
        $groupId = 'group-inventory'
        Mock -ModuleName M365Internals Invoke-RestMethod {
            '{"value":[{"id":"policy:inventory","name":"Inventory","ruleSetCount":1}]}' | ConvertFrom-Json
        }
    }

    It 'returns the tenant list envelope through the fixed bearer transport' {
        $result = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken

        $result.PSObject.TypeNames[0] | Should -Be 'M365PowerPlatform.RuleBasedPolicyList'
        $result.value.GetType().IsArray | Should -BeTrue
        $result.value[0].id | Should -Be $policyId
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            "$Uri" -ceq 'https://api.powerplatform.com/governance/ruleBasedPolicies?api-version=2024-10-01' -and
            $Method -eq 'Get' -and $Authentication -eq 'Bearer' -and $Token -eq $accessToken -and
            $MaximumRedirection -eq 0 -and $null -eq $WebSession -and $null -eq $Body
        }
    }

    It 'returns detail directly and encodes the published string ID as one segment' {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            '{"id":"policy:inventory","ruleSets":[{"id":"rule","inputs":{"enabled":true}}]}' | ConvertFrom-Json
        }
        $result = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -PolicyId $policyId

        $result.PSObject.TypeNames[0] | Should -Be 'M365PowerPlatform.RuleBasedPolicy'
        $result.id | Should -Be $policyId
        $result.ruleSets[0].inputs.enabled | Should -BeTrue
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri.OriginalString -ceq 'https://api.powerplatform.com/governance/ruleBasedPolicies/policy%3Ainventory?api-version=2024-10-01' -and
            $Method -eq 'Get' -and $MaximumRedirection -eq 0
        }
    }

    It 'returns the assignment envelope with includeRuleSetCounts=<QueryValue>' -TestCases @(
        @{ Include = $true; QueryValue = 'true' }
        @{ Include = $false; QueryValue = 'false' }
    ) {
        param($Include, $QueryValue)
        Mock -ModuleName M365Internals Invoke-RestMethod {
            '{"value":[{"policyId":"policy:inventory","resourceId":"group-inventory","resourceType":"EnvironmentGroup"}]}' | ConvertFrom-Json
        }
        $result = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -EnvironmentGroupId $groupId -IncludeRuleSetCounts $Include

        $result.PSObject.TypeNames[0] | Should -Be 'M365PowerPlatform.RuleBasedPolicyAssignmentList'
        $result.value.GetType().IsArray | Should -BeTrue
        $result.value[0].policyId | Should -Be $policyId
        $result.value[0].resourceId | Should -Be $groupId
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            "$Uri" -ceq "https://api.powerplatform.com/governance/ruleBasedPolicies/environmentGroups/$groupId/assignments?includeRuleSetCounts=$QueryValue&api-version=2024-10-01" -and
            $Method -eq 'Get' -and $MaximumRedirection -eq 0
        }
    }

    It 'preserves empty arrays in raw, JSON and default modes without following a continuation' {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            '{"value":[],"nextLink":"https://example.test/continuation"}' | ConvertFrom-Json
        }

        $raw = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -Raw
        $json = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -RawJson | ConvertFrom-Json
        $default = Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken
        $raw.PSObject.TypeNames | Should -Not -Contain 'M365PowerPlatform.RuleBasedPolicyList'
        $raw.value.Count | Should -Be 0
        $json.value.Count | Should -Be 0
        $default.value.Count | Should -Be 0
        $json.nextLink | Should -Be $raw.nextLink
        (Get-Command Get-M365PowerPlatformRuleBasedPolicy).Parameters.Keys | Should -Not -Contain 'NextLink'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 3
    }

    It 'requires an explicit Boolean only in the assignment parameter set' {
        $sets = (Get-Command Get-M365PowerPlatformRuleBasedPolicy).ParameterSets
        $counts = ($sets | Where-Object Name -eq 'ListGroupAssignments').Parameters |
            Where-Object Name -eq 'IncludeRuleSetCounts'
        $counts.IsMandatory | Should -BeTrue
        $counts.ParameterType | Should -Be ([bool])

        { Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -PolicyId $policyId -IncludeRuleSetCounts $true } | Should -Throw
        { Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -EnvironmentGroupId $groupId -IncludeRuleSetCounts 'false' } | Should -Throw
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'rejects an invalid identifier before transport' -ForEach @(
        @{ Id = '' }
        @{ Id = ' ' }
        @{ Id = '..' }
        @{ Id = 'group/assignments' }
        @{ Id = 'group\assignments' }
        @{ Id = '%2E%2E' }
        @{ Id = 'policy?api-version=1' }
        @{ Id = 'policy#fragment' }
    ) {
        { Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -PolicyId $Id } | Should -Throw
        { Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -EnvironmentGroupId $Id -IncludeRuleSetCounts $false } | Should -Throw
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'reports HTTP <Status> safely and makes no follow-up request' -ForEach @(
        @{ Status = 302 }
        @{ Status = 400 }
        @{ Status = 401 }
        @{ Status = 403 }
        @{ Status = 404 }
        @{ Status = 500 }
    ) {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            throw [System.Net.Http.HttpRequestException]::new(
                'Synthetic response with private details and Location https://example.test',
                $null,
                [System.Net.HttpStatusCode]$Status
            )
        }

        $failure = { Get-M365PowerPlatformRuleBasedPolicy -AccessToken $accessToken -RawJson } |
            Should -Throw "*HTTP $Status*" -PassThru
        $failure.Exception.Message | Should -Not -Match 'private details|example\.test'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Method -eq 'Get' -and $MaximumRedirection -eq 0
        }
    }
}
