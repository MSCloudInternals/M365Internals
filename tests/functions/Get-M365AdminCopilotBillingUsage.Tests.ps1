Describe 'Get-M365AdminCopilotBillingUsage Cost management reads' {
    It 'routes <Name> to its Cost management endpoint' -TestCases @(
        @{ Name = 'Personas'; Path = '/admin/api/neptunelicensing/personas' }
        @{ Name = 'ModelPolicies'; Path = '/admin/api/neptunelicensing/modelpolicies' }
        @{ Name = 'ConsumptionSummary'; Path = '/admin/api/neptunelicensing/consumption/summary' }
    ) {
        param($Name, $Path)

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        }

        $result = Get-M365AdminCopilotBillingUsage -Name $Name -Force -RawJson | ConvertFrom-Json

        $result.value.GetType().IsArray | Should -BeTrue
        $result.value.Count | Should -Be 0
        $expectedPath = $Path
        $expectedCacheKey = "M365AdminCopilotBillingUsage:$Name"
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Path -eq $expectedPath -and $CacheKey -eq $expectedCacheKey -and $Force
        }
    }
}

Describe 'Get-M365AdminCopilotBillingUsage shared reads' {
    BeforeEach {
        $billingPaths = @(
            '/_api/v2.1/billingPolicies'
            '/_api/v2.1/billingPolicies?budgets=true'
            '/admin/api/tenant/billingAccountsWithShell'
            '/fd/arm/providers/Microsoft.Billing/billingAccounts?api-version=2020-05-01'
            '/admin/api/tenant/azureSubscriptions'
            '/_api/v2.1/billingPolicies?feature=M365CopilotChat'
        )

        InModuleScope M365Internals {
            $script:previousBillingTestCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
        }

        $billingTest = @{
            Uris = @($billingPaths | ForEach-Object { "https://admin.cloud.microsoft$_" })
            Requests = [System.Collections.Generic.List[object]]::new()
            NullFirst = $false
        }

        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $requests = $billingTest.Requests
            $requests.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Headers = $Headers })
            if (-not $billingTest.NullFirst -or $requests.Count -ne 1) {
                [pscustomobject]@{ Marker = $requests.Count; Value = @() }
            }
        }
    }

    AfterEach {
        InModuleScope M365Internals {
            $script:m365CacheStore = $script:previousBillingTestCache
            Remove-Variable previousBillingTestCache -Scope Script
        }
    }

    It 'issues six ordered GETs and shares unique response markers for <Mode>' -ForEach @(
        @{ Mode = 'grouped'; Options = @{}; Properties = 'BillingPolicies,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = 'M365Admin.CopilotBillingUsage' }
        @{ Mode = 'raw'; Options = @{ Raw = $true }; Properties = 'BillingPolicies,BillingPolicyBudgets,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = 'M365Admin.CopilotBillingUsage.Raw' }
        @{ Mode = 'JSON'; Options = @{ RawJson = $true }; Properties = 'BillingPolicies,BillingPolicyBudgets,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = $null }
    ) {
        $requests = $billingTest.Requests
        $null = Get-M365AdminCopilotBillingUsage @Options
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris -join ',')
        $requests.Clear()

        $null = Get-M365AdminCopilotBillingUsage @Options
        $requests.Count | Should -Be 0

        $result = Get-M365AdminCopilotBillingUsage -Name All -Force @Options
        ($requests.Uri | Select-Object -Unique) -join ',' | Should -BeExactly ($billingTest.Uris -join ',')
        $requests.Count | Should -Be 6
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris -join ',')
        @($requests | Where-Object { $_.Method -cne 'Get' -or $null -ne $_.Headers }).Count | Should -Be 0
        if ($Type) {
            $result.PSObject.TypeNames[0] | Should -BeExactly $Type
            foreach ($section in 'BillingPolicies', 'PayAsYouGoServices', 'HighUsageUsers', 'BillingAccounts') {
                $result.$section.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.CopilotBillingUsage.$section"
            }
        }
        else {
            $result | Should -BeOfType [string]
            $result = $result | ConvertFrom-Json
        }
        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly $Properties
        $result.BillingPolicies.Policies.Marker | Should -Be 1
        $result.PayAsYouGoServices.Policies.Marker | Should -Be 1
        $result.HighUsageUsers.Policies.Marker | Should -Be 1
        $result.BillingPolicies.PolicyBudgets.Marker | Should -Be 2
        $result.BillingAccounts.ShellBillingAccounts.Marker | Should -Be 3
        $result.BillingPolicies.BillingAccounts.ShellBillingAccounts.Marker | Should -Be 3
        $result.BillingAccounts.ArmBillingAccounts.Marker | Should -Be 4
        $result.BillingPolicies.BillingAccounts.ArmBillingAccounts.Marker | Should -Be 4
        $result.AzureSubscriptions.Marker | Should -Be 5
        $result.BillingPolicies.AzureSubscriptions.Marker | Should -Be 5
        $result.PayAsYouGoServices.CopilotChatPolicy.Marker | Should -Be 6
        $result.HighUsageUsers.DataBacked | Should -BeFalse
        if ($Options.Count -gt 0) {
            $result.BillingPolicyBudgets.Marker | Should -Be 2
        }
        $result.BillingPolicies.Policies.Value.GetType().IsArray | Should -BeTrue
        $result.BillingPolicies.Policies.Value.Count | Should -Be 0
    }

    It 'uses the existing persistent cache on a warm grouped call and refreshes it with Force' {
        $cold = Get-M365AdminCopilotBillingUsage
        $requests = $billingTest.Requests
        $requests.Count | Should -Be 6
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris -join ',')

        $warm = Get-M365AdminCopilotBillingUsage
        $requests.Count | Should -Be 6
        $warm.HighUsageUsers.Policies.Marker | Should -Be $cold.BillingPolicies.Policies.Marker

        $fresh = Get-M365AdminCopilotBillingUsage -Force
        $requests.Count | Should -Be 12
        ($requests.Uri[6..11] -join ',') | Should -BeExactly ($billingTest.Uris -join ',')
        $fresh.BillingPolicies.Policies.Marker | Should -Be 7
        $fresh.HighUsageUsers.Policies.Marker | Should -Be 7

        foreach ($selector in 'BillingPolicies', 'PayAsYouGoServices', 'HighUsageUsers') {
            (Get-M365AdminCopilotBillingUsage -Name $selector).Policies.Marker | Should -Be 7
        }
        $requests.Count | Should -Be 12
    }

    It 'shares the policies cached by <Name> with All and the other selectors after Force' -ForEach @(
        @{ Name = 'BillingPolicies'; Reads = @(0, 1, 2, 3, 4); Remaining = @(5) }
        @{ Name = 'PayAsYouGoServices'; Reads = @(0, 5); Remaining = @(1, 2, 3, 4) }
        @{ Name = 'HighUsageUsers'; Reads = @(0); Remaining = @(1, 2, 3, 4, 5) }
    ) {
        $requests = $billingTest.Requests
        $cold = Get-M365AdminCopilotBillingUsage -Name $Name
        $cold.Policies.Marker | Should -Be 1
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris[$Reads] -join ',')

        $all = Get-M365AdminCopilotBillingUsage -Name All
        $requests.Count | Should -Be 6
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris[$Reads + $Remaining] -join ',')
        $all.BillingPolicies.Policies.Marker | Should -Be 1
        $all.BillingPolicies.PolicyBudgets.Marker | Should -BeGreaterThan 1

        $fresh = Get-M365AdminCopilotBillingUsage -Name $Name -Force
        $fresh.Policies.Marker | Should -Be 7
        ($requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris[$Reads + $Remaining + $Reads] -join ',')
        foreach ($selector in 'BillingPolicies', 'PayAsYouGoServices', 'HighUsageUsers') {
            (Get-M365AdminCopilotBillingUsage -Name $selector).Policies.Marker | Should -Be 7
        }
        $requests.Count | Should -Be (6 + $Reads.Count)
    }

    It 'retries a null response at its next projection and reuses the successful response' {
        $billingTest.NullFirst = $true
        $result = Get-M365AdminCopilotBillingUsage -Force

        $result.BillingPolicies.Policies | Should -BeNullOrEmpty
        $result.PayAsYouGoServices.Policies.Marker | Should -Be 6
        $result.HighUsageUsers.Policies.Marker | Should -Be 6
        $billingTest.Requests.Count | Should -Be 7
    }

    It 'preserves a terminating portal failure and stops subsequent reads' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Billing fixture failure' } -ParameterFilter {
            $Uri -ceq 'https://admin.cloud.microsoft/_api/v2.1/billingPolicies?budgets=true'
        }

        { Get-M365AdminCopilotBillingUsage -Force } | Should -Throw '*Failed to retrieve M365 admin portal data*'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Exactly -Times 2
    }

    It 'keeps the standalone <Name> request sequence and JSON projection' -ForEach @(
        @{ Name = 'BillingPolicies'; Reads = @(0, 1, 2, 3, 4); Property = 'Policies' }
        @{ Name = 'BillingPolicyBudgets'; Reads = @(1); Property = $null }
        @{ Name = 'BillingAccounts'; Reads = @(2, 3); Property = 'ShellBillingAccounts' }
        @{ Name = 'AzureSubscriptions'; Reads = @(4); Property = $null }
        @{ Name = 'PayAsYouGoServices'; Reads = @(0, 5); Property = 'Policies' }
        @{ Name = 'HighUsageUsers'; Reads = @(0); Property = 'Policies' }
    ) {
        $result = Get-M365AdminCopilotBillingUsage -Name $Name -Force -RawJson | ConvertFrom-Json
        ($billingTest.Requests.Uri -join ',') | Should -BeExactly ($billingTest.Uris[$Reads] -join ',')
        if ($Property) {
            $result = $result.$Property
        }
        $result.Marker | Should -Be 1
        $warm = Get-M365AdminCopilotBillingUsage -Name $Name -RawJson | ConvertFrom-Json
        if ($Property) {
            $warm = $warm.$Property
        }
        $warm.Marker | Should -Be 1
        $billingTest.Requests.Count | Should -Be $Reads.Count
    }
}
