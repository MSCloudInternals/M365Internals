Describe 'Get-M365AdminCopilotSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
    }

    Context 'Copilot settings pages' {
        BeforeAll {
            $pages = @{
                ViewAll = @('Recommendations', 'Dismissed', 'SecurityCopilotAuth', 'AzureSubscriptions', 'CopilotChatBillingPolicy')
            }
            $pages.Optimize = $pages.ViewAll + @('AuditEnabled', 'AIBaselineSummary', 'PurviewForAISetting', 'ComplianceRecommendation', 'DefaultDlpPolicy')
        }

        BeforeEach {
            $requests = [System.Collections.Generic.List[string]]::new()
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                $requests.Add($CacheKey)
                [pscustomobject]@{
                    Key = $CacheKey
                    Items = @([pscustomobject]@{ Read = $requests.Count; Labels = @('original') })
                }
            }
        }

        It 'builds independent typed pages from one read per setting with Force=<Forced>' -ForEach @(
            @{ Forced = $false; Options = @{} }
            @{ Forced = $true; Options = @{ Name = 'All'; Force = $true } }
        ) {
            $result = Get-M365AdminCopilotSetting @Options

            $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotSetting'
            $result.PSObject.Properties.Name | Should -BeExactly @('Optimize', 'ViewAll')
            $result.Optimize.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotSetting.Optimize'
            $result.ViewAll.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotSetting.ViewAll'
            $result.Optimize.PSObject.Properties.Name | Should -BeExactly $pages.Optimize
            $result.ViewAll.PSObject.Properties.Name | Should -BeExactly $pages.ViewAll
            $requests | Should -BeExactly ($pages.Optimize -replace '^', 'M365AdminCopilotSetting:')
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 10 -ParameterFilter { $Force -eq $Forced }

            foreach ($leaf in $pages.ViewAll) {
                $original = $result.Optimize.$leaf
                $copy = $result.ViewAll.$leaf
                $copy.Key | Should -BeExactly "M365AdminCopilotSetting:$leaf"
                $copy.Items[0].Read | Should -Be $original.Items[0].Read
                $copy.Items[0].Labels[0] = 'changed in ViewAll'
                $original.Items[0].Labels[0] | Should -BeExactly 'original'
                $original.Items[0].Read = -1
                $copy.Items[0].Read | Should -BeGreaterThan 0
            }
        }

        It 'returns independent unavailable results for a single failed shared read' {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                throw 'Response status code does not indicate success: 404 (Not Found).'
            } -ParameterFilter { $CacheKey -eq 'M365AdminCopilotSetting:SecurityCopilotAuth' }

            $result = Get-M365AdminCopilotSetting -Name All -Force

            foreach ($page in $result.Optimize, $result.ViewAll) {
                $page.SecurityCopilotAuth.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
                $page.SecurityCopilotAuth.HttpStatusCode | Should -Be 404
                $page.AzureSubscriptions.Key | Should -BeExactly 'M365AdminCopilotSetting:AzureSubscriptions'
            }
            $result.ViewAll.SecurityCopilotAuth.Name = 'changed'
            $result.Optimize.SecurityCopilotAuth.Name | Should -BeExactly 'SecurityCopilotAuth'
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 10
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
                $CacheKey -eq 'M365AdminCopilotSetting:SecurityCopilotAuth' -and $Force
            }
        }

        It 'preserves the ordered <Page> payload in <Mode> mode' -ForEach @(
            @{ Page = 'Optimize'; Mode = 'default'; Options = @{ Name = 'Optimize' } }
            @{ Page = 'Optimize'; Mode = 'raw'; Options = @{ Name = 'Optimize'; Raw = $true } }
            @{ Page = 'Optimize'; Mode = 'JSON'; Options = @{ Name = 'Optimize'; RawJson = $true } }
            @{ Page = 'ViewAll'; Mode = 'default'; Options = @{ Name = 'ViewAll' } }
            @{ Page = 'ViewAll'; Mode = 'raw'; Options = @{ Name = 'ViewAll'; Raw = $true } }
            @{ Page = 'ViewAll'; Mode = 'JSON'; Options = @{ Name = 'ViewAll'; RawJson = $true } }
            @{ Page = 'Raw'; Mode = 'raw'; Options = @{ Raw = $true } }
            @{ Page = 'Raw'; Mode = 'JSON'; Options = @{ Name = 'All'; RawJson = $true } }
            @{ Page = 'Raw'; Mode = 'JSON with Raw'; Options = @{ Raw = $true; RawJson = $true } }
        ) {
            $result = Get-M365AdminCopilotSetting @Options -Force
            if ($Options.RawJson) {
                $result | Should -BeOfType ([string])
                $result = $result | ConvertFrom-Json
            }
            else {
                $result.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.CopilotSetting.$Page"
            }

            $expected = if ($Page -eq 'ViewAll') { $pages.ViewAll } else { $pages.Optimize }
            $result.PSObject.Properties.Name | Should -BeExactly $expected
            foreach ($leaf in $expected) {
                $result.$leaf.Key | Should -BeExactly "M365AdminCopilotSetting:$leaf"
            }
            $requests | Should -BeExactly ($expected -replace '^', 'M365AdminCopilotSetting:')
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times $expected.Count -ParameterFilter { $Force }
        }

        It 'keeps successful leaves when audit and compliance fail in <Page>' -ForEach @(
            @{ Page = 'Optimize'; Options = @{ Name = 'Optimize' } }
            @{ Page = 'raw All'; Options = @{ Raw = $true } }
        ) {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                throw 'Response status code does not indicate success: 404 (Not Found).'
            } -ParameterFilter { $CacheKey -in 'M365AdminCopilotSetting:AuditEnabled', 'M365AdminCopilotSetting:ComplianceRecommendation' }

            $result = Get-M365AdminCopilotSetting @Options -Force

            $result.PSObject.Properties.Name | Should -BeExactly $pages.Optimize
            foreach ($leaf in 'AuditEnabled', 'ComplianceRecommendation') {
                $result.$leaf.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
                $result.$leaf.Name | Should -BeExactly $leaf
                $result.$leaf.HttpStatusCode | Should -Be 404
            }
            $result.DefaultDlpPolicy.Key | Should -BeExactly 'M365AdminCopilotSetting:DefaultDlpPolicy'
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 10
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 10 -ParameterFilter { $Force }
        }

        It 'propagates an audit failure when requested individually' {
            Mock -ModuleName M365Internals Get-M365AdminPortalData { throw 'Synthetic audit failure' }

            { Get-M365AdminCopilotSetting -Name AuditEnabled } | Should -Throw '*Synthetic audit failure*'
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1
        }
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
