Describe 'Get-M365AdminCopilotSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
    }

    It 'wraps tenant-scoped setting failures with licensing or provisioning guidance' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 404 (Not Found).'
        } -ParameterFilter { $Path -eq '/admin/api/copilotsettings/securitycopilot/auth' }

        $result = Get-M365AdminCopilotSetting -Name SecurityCopilotAuth

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Name | Should -Be 'SecurityCopilotAuth'
        $result.Reason | Should -Be 'ProvisioningOrLicensing'
        $result.HttpStatusCode | Should -Be 404
        $result.SuggestedAction | Should -Match 'license|provision'
    }

    It 'retrieves only the signed-in administrator panel preferences when explicitly selected' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ LastPanelOpenTime = 1700000000000L }
        } -ParameterFilter { $Path -eq '/admin/api/copilot/getPreferences' }

        $result = Get-M365AdminCopilotSetting -Name PanelPreferences -Force -Raw

        $result.LastPanelOpenTime | Should -Be 1700000000000L
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/copilot/getPreferences' -and
            $CacheKey -eq 'M365AdminCopilotSetting:PanelPreferences' -and $Force
        }
        Should -Invoke Get-M365PortalTenantId -ModuleName M365Internals -Times 0 -Exactly
    }

    Context 'CodeAutoApprove' {
        BeforeEach {
            Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
            Mock -ModuleName M365Internals Get-M365Cache {}
            Mock -ModuleName M365Internals Clear-M365Cache {}
            Mock -ModuleName M365Internals Set-M365Cache {}
            Mock -ModuleName M365Internals Invoke-M365PortalRequest {
                [pscustomobject]@{
                    IsDefaultPolicy      = $false
                    Policy               = 'fixture-policy'
                    DefaultPolicyValue   = 'fixture-default'
                    PolicyAssignmentType = 123
                }
            }
        }

        It 'preserves the policy payload in <Mode> mode using a single GET' -ForEach @(
            @{ Mode = 'default'; Options = @{}; Forced = $false }
            @{ Mode = 'raw'; Options = @{ Raw = $true }; Forced = $false }
            @{ Mode = 'JSON'; Options = @{ RawJson = $true; Force = $true }; Forced = $true }
        ) {
            $result = Get-M365AdminCopilotSetting -Name CodeAutoApprove @Options
            if ($Options.RawJson) {
                $result | Should -BeOfType ([string])
                $result = $result | ConvertFrom-Json
            }

            $result.IsDefaultPolicy | Should -BeOfType ([bool])
            $result.IsDefaultPolicy | Should -BeFalse
            $result.Policy | Should -BeExactly 'fixture-policy'
            $result.DefaultPolicyValue | Should -BeExactly 'fixture-default'
            $result.PolicyAssignmentType.GetType().Name | Should -BeIn @("Int32", "Int64")
            $result.PolicyAssignmentType | Should -Be 123

            Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/copilotsettings/CopilotCodeAutoApprove/settinginfo' -and
                $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body
            }
            Should -Invoke Get-M365PortalTenantId -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $CacheKey -eq 'M365AdminCopilotSetting:CodeAutoApprove'
            }
            $expectedClearCount = [int]$Forced
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times $expectedClearCount -Exactly -ParameterFilter {
                $CacheKey -eq 'M365AdminCopilotSetting:CodeAutoApprove'
            }
        }

        It 'propagates the shared transport failure without caching it or attempting another request' {
            Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Fixture request failed.' }

            { Get-M365AdminCopilotSetting -Name CodeAutoApprove } |
                Should -Throw '*Failed to retrieve M365 admin portal data for the requested endpoint*'
            Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        }
    }
}
