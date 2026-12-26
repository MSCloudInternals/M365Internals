Describe 'Get-M365AdminUserOwnedAppSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/admin/api/settings/apps/store' {
                    [pscustomobject]@{ Enabled = $true }
                }
                '/admin/api/storesettings/iwpurchaseallowed' {
                    $true
                }
                '/fd/m365licensing/v1/policies/autoclaim' {
                    [pscustomobject]@{ tenantPolicyValue = 'Enabled' }
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }
    }

    It 'returns grouped data by default' {
        $result = Get-M365AdminUserOwnedAppSetting

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserOwnedAppSetting'
        $result.StoreAccess | Should -Be $true
        $result.InAppPurchasesAllowed | Should -Be $true
        $result.AutoClaimPolicy.tenantPolicyValue | Should -Be 'Enabled'
    }

    It 'normalizes StoreAccess to a Boolean for direct reads' {
        $result = Get-M365AdminUserOwnedAppSetting -Name StoreAccess

        $result | Should -BeOfType ([bool])
        $result | Should -Be $true
    }

    It 'projects Enabled (<Value>) for both StoreAccess and All' -ForEach @(
        @{ Value = 'false'; Expected = $false }
        @{ Value = 'TRUE'; Expected = $true }
        @{ Value = $false; Expected = $false }
        @{ Value = $null; Expected = $null }
        @{ Value = ' false '; Expected = ' false ' }
        @{ Value = 'unknown'; Expected = 'unknown' }
        @{ Value = 0; Expected = 0 }
        @{ Value = @('false'); Expected = @('false') }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Enabled = $Value }
        } -ParameterFilter { $Path -eq '/admin/api/settings/apps/store' }

        $single = Get-M365AdminUserOwnedAppSetting -Name StoreAccess
        $group = Get-M365AdminUserOwnedAppSetting -Name All

        $expectedJson = ConvertTo-Json -InputObject $Expected -Compress
        ConvertTo-Json -InputObject $single -Compress | Should -BeExactly $expectedJson
        ConvertTo-Json -InputObject $group.StoreAccess -Compress | Should -BeExactly $expectedJson
    }

    It 'preserves the string and sibling fields in <Section> raw outputs' -ForEach @(
        @{ Section = 'StoreAccess' }
        @{ Section = 'All' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Enabled = 'false'; Source = 'policy' }
        } -ParameterFilter { $Path -eq '/admin/api/settings/apps/store' }

        $raw = Get-M365AdminUserOwnedAppSetting -Name $Section -Raw
        $json = Get-M365AdminUserOwnedAppSetting -Name $Section -RawJson | ConvertFrom-Json
        foreach ($payload in $raw, $json) {
            $store = if ($Section -eq 'All') { $payload.StoreAccess } else { $payload }
            $store.Enabled | Should -BeOfType ([string])
            $store.Enabled | Should -BeExactly 'false'
            $store.Source | Should -Be 'policy'
        }
    }

    It 'returns the unmodified StoreAccess payload when Raw is used' {
        $result = Get-M365AdminUserOwnedAppSetting -Name StoreAccess -Raw

        $result.Enabled | Should -Be $true
        $result | Should -Not -BeOfType ([bool])
    }

    It 'returns grouped raw payloads as JSON when RawJson is used' {
        $result = Get-M365AdminUserOwnedAppSetting -RawJson

        $result | Should -BeOfType ([string])
        $result | Should -Match '"StoreAccess"'
        $result | Should -Match '"Enabled"\s*:\s*true'
    }

    It 'maps <Name> to <ExpectedPath>' -TestCases @(
        @{ Name = 'StoreAccess'; ExpectedPath = '/admin/api/settings/apps/store' }
        @{ Name = 'InAppPurchasesAllowed'; ExpectedPath = '/admin/api/storesettings/iwpurchaseallowed' }
        @{ Name = 'AutoClaimPolicy'; ExpectedPath = '/fd/m365licensing/v1/policies/autoclaim' }
    ) {
        param (
            $Name,
            $ExpectedPath
        )

        $expectedCacheKey = "M365AdminUserOwnedAppSetting:$Name"

        Get-M365AdminUserOwnedAppSetting -Name $Name | Out-Null

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq $ExpectedPath -and $CacheKey -eq $expectedCacheKey
        }
    }

    Context 'when StoreAccess returns no payload' {
        BeforeEach {
            Mock -ModuleName M365Internals Get-M365AdminPortalData { $null } -ParameterFilter {
                $Path -eq '/admin/api/settings/apps/store'
            }
        }

        It 'preserves the missing leaf in <OutputMode> output' -ForEach @(
            @{ OutputMode = 'default'; OutputArguments = @{} }
            @{ OutputMode = 'raw'; OutputArguments = @{ Raw = $true } }
            @{ OutputMode = 'raw JSON'; OutputArguments = @{ RawJson = $true } }
        ) {
            $result = Get-M365AdminUserOwnedAppSetting -Name StoreAccess @OutputArguments
            ($null -eq $result) | Should -BeTrue
        }

        It 'retains the other settings in the typed group' {
            $result = Get-M365AdminUserOwnedAppSetting

            $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserOwnedAppSetting'
            ($null -eq $result.StoreAccess) | Should -BeTrue
            $result.InAppPurchasesAllowed | Should -BeTrue
            $result.AutoClaimPolicy.tenantPolicyValue | Should -Be 'Enabled'
        }
    }

    It 'wraps unavailable grouped leaf results in standardized objects' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 400 (Bad Request).'
        } -ParameterFilter { $Path -eq '/admin/api/storesettings/iwpurchaseallowed' }

        $result = Get-M365AdminUserOwnedAppSetting

        $result.InAppPurchasesAllowed.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.InAppPurchasesAllowed.Name | Should -Be 'InAppPurchasesAllowed'
        $result.InAppPurchasesAllowed.Reason | Should -Be 'ProvisioningOrLicensing'
        $result.InAppPurchasesAllowed.HttpStatusCode | Should -Be 400
        $result.InAppPurchasesAllowed.SuggestedAction | Should -Match 'license|provision'
    }
}
