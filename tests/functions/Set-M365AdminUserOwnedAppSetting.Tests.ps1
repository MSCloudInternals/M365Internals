Describe 'Set-M365AdminUserOwnedAppSetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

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
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $ExpectedConnection.TenantId -eq 'tenant-1234' -and $ExpectedConnection.Generation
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
            $names = 'LetUsersAccessOfficeStore', 'LetUsersStartTrials', 'LetUsersAutoClaimLicenses'
            $failure.FullyQualifiedErrorId | Should -BeExactly 'M365UserOwnedAppPartialUpdate'
            $failure.CategoryInfo.Category | Should -Be 'WriteError'
            $failure.TargetObject.CompletedSettings.GetType() | Should -Be ([string[]])
            $failure.TargetObject.CompletedSettings | Should -BeExactly $names[0..($FailAt - 2)]
            $failure.TargetObject.StoppedAt | Should -BeExactly $names[$FailAt - 1]
            $failure.Exception.Message | Should -Match 'earlier update succeeded'
        }
        else {
            $failure.Exception.Message | Should -Be 'Synthetic write failure'
        }
    }

    It 'reports only <First> before auto-claim when the other toggle was omitted' -ForEach @(
        @{ First = 'LetUsersAccessOfficeStore' }
        @{ First = 'LetUsersStartTrials' }
    ) {
        $changes = @{ $First = $false; LetUsersAutoClaimLicenses = $false }
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            throw 'Synthetic auto-claim failure'
        } -ParameterFilter { $Path -eq '/fd/m365licensing/v1/policies/autoclaim' }

        $failure = { Set-M365AdminUserOwnedAppSetting @changes -PassThru -Confirm:$false } |
            Should -Throw -PassThru
        $failure.TargetObject.CompletedSettings | Should -BeExactly @($First)
        $failure.TargetObject.StoppedAt | Should -BeExactly 'LetUsersAutoClaimLicenses'
        $failure.Exception.Message | Should -Match "Acknowledged: $First\. Stopped at: LetUsersAutoClaimLicenses"
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Exactly -Times 2
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Exactly -Times 0
    }

    It 'identifies a stopped step even when its route cannot be resolved' {
        Mock -ModuleName M365Internals Get-M365AdminSettingDefinition {
            @{ Method = 'Post'; Path = '/admin/api/settings/apps/store' }
        } -ParameterFilter { $Name -eq 'StoreAccess' }
        Mock -ModuleName M365Internals Get-M365AdminSettingDefinition {
            throw 'Missing trials definition'
        } -ParameterFilter { $Name -eq 'LetUsersStartTrials' }

        $failure = { Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $false -PassThru -Confirm:$false } |
            Should -Throw '*Missing trials definition*' -PassThru
        $failure.TargetObject.CompletedSettings | Should -BeExactly @('LetUsersAccessOfficeStore')
        $failure.TargetObject.StoppedAt | Should -BeExactly 'LetUsersStartTrials'
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Exactly -Times 0
    }

    It 'skips all three writes, cache invalidation and readback under WhatIf with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteContext { throw 'Unexpected connection lookup during preview' }
        $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $true -LetUsersAutoClaimLicenses $true -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }
}

Describe 'Set-M365AdminUserOwnedAppSetting connection changes' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Get-M365AdminUserOwnedAppSetting { 'grouped settings' }
    }

    It 'stops dispatch after write <ChangeAfter> when the connection changes to <Tenant>' -ForEach @(
        @{ ChangeAfter = 1; Tenant = 'other-tenant' }
        @{ ChangeAfter = 2; Tenant = 'other-tenant' }
        @{ ChangeAfter = 1; Tenant = 'tenant-1234' }
        @{ ChangeAfter = 2; Tenant = 'tenant-1234' }
    ) {
        $script:replacementTenant = $Tenant
        $script:changeAfter = $ChangeAfter
        $script:sent = 0
        Mock -ModuleName M365Internals Invoke-RestMethod {
            $script:sent++
            if ($script:sent -eq $script:changeAfter) {
                InModuleScope M365Internals -Parameters @{ NewTenant = $script:replacementTenant } {
                    param($NewTenant)
                    $script:m365PortalConnectionGeneration = [guid]::NewGuid()
                    $script:m365PortalConnection.TenantId = $NewTenant
                }
            }
        }

        $failure = { Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $false -LetUsersAutoClaimLicenses $true -PassThru -Confirm:$false -ErrorAction SilentlyContinue } |
            Should -Throw '*earlier update succeeded*connection changed*' -PassThru
        $failure.TargetObject.CompletedSettings.Count | Should -Be $ChangeAfter
        $failure.TargetObject.StoppedAt | Should -BeExactly @('LetUsersStartTrials', 'LetUsersAutoClaimLicenses')[$ChangeAfter - 1]

        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times $ChangeAfter -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'skips grouped readback after a reconnect following the last confirmed write' {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            InModuleScope M365Internals { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
            'write response'
        }

        $output = @(Set-M365AdminUserOwnedAppSetting -LetUsersStartTrials $true -PassThru -Confirm:$false)

        $output.Count | Should -Be 0
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'checks the grouped read paths even when only Office Store access was written' {
        InModuleScope M365Internals {
            $cookie = [System.Net.Cookie]::new('s.UserTenantId', [guid]::NewGuid().ToString(), '/admin/api/storesettings/iwpurchaseallowed', 'admin.cloud.microsoft')
            $script:m365PortalSession.Cookies.Add($cookie)
        }
        Mock -ModuleName M365Internals Invoke-RestMethod { 'write response' }

        $output = @(Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -PassThru -Confirm:$false)

        $output.Count | Should -Be 0
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke Get-M365AdminUserOwnedAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }
}
