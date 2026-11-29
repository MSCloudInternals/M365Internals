Describe 'Get-M365AdminCopilotSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 404 (Not Found).'
        } -ParameterFilter { $Path -eq '/admin/api/copilotsettings/securitycopilot/auth' }
    }

    It 'wraps tenant-scoped setting failures with licensing or provisioning guidance' {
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
}
