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
    BeforeAll {
        $billingPaths = @(
            '/_api/v2.1/billingPolicies'
            '/_api/v2.1/billingPolicies?budgets=true'
            '/admin/api/tenant/billingAccountsWithShell'
            '/fd/arm/providers/Microsoft.Billing/billingAccounts?api-version=2020-05-01'
            '/admin/api/tenant/azureSubscriptions'
            '/_api/v2.1/billingPolicies?feature=M365CopilotChat'
        )
        $billingUris = @($billingPaths | ForEach-Object { "https://admin.cloud.microsoft$_" })
    }

    BeforeEach {
        InModuleScope M365Internals {
            $script:previousBillingTestCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
        }

        $global:copilotBillingTest = @{
            Requests = [System.Collections.Generic.List[object]]::new()
            NullFirst = $false
        }

        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $requests = $global:copilotBillingTest.Requests
            $requests.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Headers = $Headers })
            if (-not $global:copilotBillingTest.NullFirst -or $requests.Count -ne 1) {
                [pscustomobject]@{ Marker = $requests.Count; Value = @() }
            }
        }
    }

    AfterEach {
        InModuleScope M365Internals {
            $script:m365CacheStore = $script:previousBillingTestCache
            Remove-Variable previousBillingTestCache -Scope Script
        }
        Remove-Variable copilotBillingTest -Scope Global
    }

    It 'issues six ordered GETs and shares unique response markers for <Mode>' -ForEach @(
        @{ Mode = 'grouped'; Options = @{}; Properties = 'BillingPolicies,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = 'M365Admin.CopilotBillingUsage' }
        @{ Mode = 'raw'; Options = @{ Raw = $true }; Properties = 'BillingPolicies,BillingPolicyBudgets,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = 'M365Admin.CopilotBillingUsage.Raw' }
        @{ Mode = 'JSON'; Options = @{ RawJson = $true }; Properties = 'BillingPolicies,BillingPolicyBudgets,PayAsYouGoServices,HighUsageUsers,BillingAccounts,AzureSubscriptions'; Type = $null }
    ) {
        # Warm the persistent cache so this also verifies Force bypasses it.
        $null = Get-M365AdminCopilotBillingUsage @Options
        $requests = $global:copilotBillingTest.Requests
        $requests.Clear()

        $result = Get-M365AdminCopilotBillingUsage -Name All -Force @Options
        ($requests.Uri | Select-Object -Unique) -join ',' | Should -BeExactly ($billingUris -join ',')
        $requests.Count | Should -Be 6
        ($requests.Uri -join ',') | Should -BeExactly ($billingUris -join ',')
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
        $requests = $global:copilotBillingTest.Requests
        $requests.Count | Should -Be 6

        $warm = Get-M365AdminCopilotBillingUsage
        $requests.Count | Should -Be 6
        $warm.HighUsageUsers.Policies.Marker | Should -Be $cold.BillingPolicies.Policies.Marker

        $fresh = Get-M365AdminCopilotBillingUsage -Force
        $requests.Count | Should -Be 12
        $fresh.BillingPolicies.Policies.Marker | Should -Be 7
        $fresh.HighUsageUsers.Policies.Marker | Should -Be 7
    }

    It 'retries a null response at its next projection and reuses the successful response' {
        $global:copilotBillingTest.NullFirst = $true
        $result = Get-M365AdminCopilotBillingUsage -Force

        $result.BillingPolicies.Policies | Should -BeNullOrEmpty
        $result.PayAsYouGoServices.Policies.Marker | Should -Be 6
        $result.HighUsageUsers.Policies.Marker | Should -Be 6
        $global:copilotBillingTest.Requests.Count | Should -Be 7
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
        ($global:copilotBillingTest.Requests.Uri -join ',') | Should -BeExactly ($billingUris[$Reads] -join ',')
        if ($Property) {
            $result = $result.$Property
        }
        $result.Marker | Should -Be 1
        $warm = Get-M365AdminCopilotBillingUsage -Name $Name -RawJson | ConvertFrom-Json
        if ($Property) {
            $warm = $warm.$Property
        }
        $warm.Marker | Should -Be 1
        $global:copilotBillingTest.Requests.Count | Should -Be $Reads.Count
    }
}
