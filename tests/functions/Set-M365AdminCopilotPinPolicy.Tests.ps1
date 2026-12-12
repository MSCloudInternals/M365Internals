Describe 'Set-M365AdminCopilotPinPolicy' {
    BeforeEach {
        InModuleScope M365Internals { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                PolicyConfigurationId = 'policy-123'
                CopilotPinningPolicy = 1
                IsEligibleForNewPinDefault = $true
                PinCopilotViewType = 1
                PinningStateForCopilotApp = $null
                IsPinCategoryEnabled = $true
                ManageInOCPS = $null
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    AfterEach {
        InModuleScope M365Internals { $script:m365PortalConnectionGeneration = $null }
    }

    It 'posts a merged Copilot pin policy payload to the policy endpoint' {
        Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/copilotpolicy/pin'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/copilotpolicy/pin' -and
            $Method -eq 'Post' -and
            $Body.PolicyConfigurationId -eq 'policy-123' -and
            $Body.CopilotPinningPolicy -eq 0 -and
            $Body.PinCopilotViewType -eq 1
        }

        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-1234'
        }
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminCopilotPinPolicy {
            [pscustomobject]@{ CopilotPinningPolicy = 0 }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false

        $result.CopilotPinningPolicy | Should -Be 0
        Should -Invoke Get-M365AdminCopilotPinPolicy -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }

    It 'does not clear cache or read back after a failed write with <Preference>' -TestCases @(
        @{ Preference = 'Stop' }
        @{ Preference = 'SilentlyContinue' }
    ) {
        param($Preference)
        Mock -ModuleName M365Internals Get-M365AdminCopilotPinPolicy { throw 'Unexpected readback' }
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Synthetic write failure' }
        $result = $null
        $failure = $null
        try {
            $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false -ErrorAction $Preference
        }
        catch { $failure = $_ }
        $result | Should -BeNullOrEmpty
        $failure.Exception.Message | Should -Match 'Synthetic write failure'
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminCopilotPinPolicy -ModuleName M365Internals -Times 0 -Exactly
    }
}