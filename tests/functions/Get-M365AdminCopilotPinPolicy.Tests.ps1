Describe 'Get-M365AdminCopilotPinPolicy' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                PolicyConfigurationId = 'policy-123'
                CopilotPinningPolicy = 1
                PinCopilotViewType = 1
            }
        }
    }

    It 'retrieves and types the Copilot pin policy payload' {
        $result = Get-M365AdminCopilotPinPolicy

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.CopilotPinPolicy'
        $result.CopilotPinningPolicy | Should -Be 1

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/copilotpolicy/pin' -and
            $CacheKey -eq 'M365AdminCopilotPinPolicy:Current'
        }
    }

    It 'retrieves app eligibility separately from the tenant pin policy' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ IsEligibleForChangingPin = $false }
        } -ParameterFilter { $Path -eq '/admin/api/settings/company/copilotpolicy/pinApp' }

        $result = Get-M365AdminCopilotPinPolicy -AppEligibility -Force -RawJson | ConvertFrom-Json

        $result.IsEligibleForChangingPin | Should -BeFalse
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/copilotpolicy/pinApp' -and
            $CacheKey -eq 'M365AdminCopilotPinPolicy:AppEligibility' -and $Force
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/copilotpolicy/pin'
        }
    }
}
