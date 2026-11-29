Describe 'Get-M365AdminAgentSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/admin/api/agenttemplates/getagenttemplates' {
                    throw 'Response status code does not indicate success: 400 (Bad Request).'
                }
                '/admin/api/agenttemplates/getpolicies?expand=true' {
                    [pscustomobject]@{ value = @() }
                }
                '/admin/api/tenant/billingAccountsWithShell' {
                    @()
                }
                '/_api/SPOInternalUseOnly.TenantAdminSettings/AutoQuotaEnabled' {
                    $false
                }
                '/admin/api/tenant/customviewfilterdefaults' {
                    [pscustomobject]@{}
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { @() }
    }

    It 'wraps template endpoint failures with licensing or provisioning guidance' {
        $result = Get-M365AdminAgentSetting -Name Templates

        $result.Templates.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Templates.Name | Should -Be 'Templates'
        $result.Templates.Reason | Should -Be 'ProvisioningOrLicensing'
        $result.Templates.HttpStatusCode | Should -Be 400
        $result.Templates.SuggestedAction | Should -Match 'license|provision'
    }

    It 'reads only the Agent map eligibility configuration when selected' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ SyntheticEligibility = $true }
        } -ParameterFilter { $Path -eq '/admin/api/agents/eligibilityconfig' }

        $result = Get-M365AdminAgentSetting -Name EligibilityConfig -Force -RawJson | ConvertFrom-Json

        $result.SyntheticEligibility | Should -BeTrue
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agents/eligibilityconfig' -and
            $CacheKey -eq 'M365AdminAgentSetting:EligibilityConfig' -and $Force
        }
    }

    It 'returns no output when the Agent map preferences response has no content' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {} -ParameterFilter {
            $Path -eq '/admin/api/agentmanagement/preferences'
        }

        Get-M365AdminAgentSetting -Name ManagementPreferences -RawJson | Should -BeNullOrEmpty

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agentmanagement/preferences' -and
            $CacheKey -eq 'M365AdminAgentSetting:ManagementPreferences' -and $Headers['x-adminapp-request'] -eq '/agents/map'
        }
    }
}
