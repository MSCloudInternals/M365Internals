Describe 'Set-M365AdminUserOwnedAppSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { }
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
        Mock -ModuleName M365Internals Get-M365AdminUserOwnedAppSetting {
            [pscustomobject]@{
                StoreAccess           = $true
                InAppPurchasesAllowed = $false
                AutoClaimPolicy       = [pscustomobject]@{ tenantPolicyValue = 'Disabled' }
            }
        }
    }

    It 'posts the Office Store access payload' {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { [pscustomobject]@{ Success = $true } }
        $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -Confirm:$false

        $result | Should -BeNullOrEmpty
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/store' -and
            $Method -eq 'Post' -and
            $Body.Count -eq 1 -and $Body.Enabled -is [bool] -and $Body.Enabled
        }
    }

    It 'puts the trials toggle to the stateful endpoint' {
        Set-M365AdminUserOwnedAppSetting -LetUsersStartTrials $false -Confirm:$false

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/storesettings/iwpurchase/false' -and
            $Method -eq 'Put' -and $null -eq $Body
        }
    }

    It 'posts the auto-claim state and returns grouped data when PassThru is used' {
        $result = Set-M365AdminUserOwnedAppSetting -LetUsersAutoClaimLicenses $false -PassThru -Confirm:$false

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/fd/m365licensing/v1/policies/autoclaim' -and
            $Method -eq 'Post' -and
            $Body.Count -eq 1 -and $Body.policyValue -ceq 'Disabled'
        }

        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Force.IsPresent
        }

        $result.StoreAccess | Should -Be $true
        $result.InAppPurchasesAllowed | Should -Be $false
    }

    It 'clears once and reads grouped settings once after all three writes succeed' {
        $script:events = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            $script:events.Add("$Method $Path")
            [pscustomobject]@{ Success = $true }
        }
        Mock -ModuleName M365Internals Clear-M365Cache { $script:events.Add("Clear $TenantId") }
        Mock -ModuleName M365Internals Get-M365AdminUserOwnedAppSetting {
            $script:events.Add("Read Force=$Force")
            [pscustomobject]@{ StoreAccess = $false }
        }

        $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $false -LetUsersStartTrials $false -LetUsersAutoClaimLicenses $false -PassThru -Confirm:$false

        $script:events.ToArray() | Should -BeExactly @(
            'Post /admin/api/settings/apps/store'
            'Put /admin/api/storesettings/iwpurchase/false'
            'Post /fd/m365licensing/v1/policies/autoclaim'
            'Clear tenant-1234'
            'Read Force=True'
        )
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/store' -and $Body.Count -eq 1 -and $Body.Enabled -is [bool] -and -not $Body.Enabled
        }
        @($result).Count | Should -Be 1
        $result.StoreAccess | Should -BeFalse
    }

    It 'throws when no values are provided' {
        { Set-M365AdminUserOwnedAppSetting -Confirm:$false } | Should -Throw 'At least one user-owned apps setting value must be provided.'
    }

    It 'stops after write <FailAt> fails with <Preference>' -TestCases @(
        @{ FailAt = 1; Preference = 'Stop' }
        @{ FailAt = 1; Preference = 'SilentlyContinue' }
        @{ FailAt = 2; Preference = 'Stop' }
        @{ FailAt = 2; Preference = 'SilentlyContinue' }
        @{ FailAt = 3; Preference = 'Stop' }
        @{ FailAt = 3; Preference = 'SilentlyContinue' }
    ) {
        param($FailAt, $Preference)
        $script:requests = [System.Collections.Generic.List[object]]::new()
        $script:failAt = $FailAt
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            $script:requests.Add(@{ Method = $Method; Path = $Path; Body = $Body })
            if ($script:requests.Count -eq $script:failAt) {
                throw 'Synthetic write failure'
            }
        }

        $result = $null
        $failure = $null
        try {
            $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $true -LetUsersAutoClaimLicenses $true -PassThru -Confirm:$false -ErrorAction $Preference
        }
        catch { $failure = $_ }

        $result | Should -BeNullOrEmpty
        $failure.Exception.Message | Should -Match 'Synthetic write failure'
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times $FailAt -Exactly
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
        $expected = @(
            @{ Method = 'Post'; Path = '/admin/api/settings/apps/store'; Body = @{ Enabled = $true } }
            @{ Method = 'Put'; Path = '/admin/api/storesettings/iwpurchase/true'; Body = $null }
            @{ Method = 'Post'; Path = '/fd/m365licensing/v1/policies/autoclaim'; Body = @{ policyValue = 'Enabled' } }
        )
        $attempts = ConvertTo-Json -InputObject $script:requests -Depth 10
        $prefix = ConvertTo-Json -InputObject @($expected[0..($FailAt - 1)]) -Depth 10
        [System.Text.Json.Nodes.JsonNode]::DeepEquals(
            [System.Text.Json.Nodes.JsonNode]::Parse($attempts),
            [System.Text.Json.Nodes.JsonNode]::Parse($prefix)) | Should -BeTrue
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times ([int]($FailAt -gt 1)) -Exactly
        if ($FailAt -gt 1) {
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
            $failure.Exception.Message | Should -Match 'earlier update succeeded'
        }
        else {
            $failure.Exception.Message | Should -Be 'Synthetic write failure'
        }
    }

    It 'skips all three writes, cache invalidation and readback under WhatIf with PassThru' {
        $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $true -LetUsersAutoClaimLicenses $true -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }
}
