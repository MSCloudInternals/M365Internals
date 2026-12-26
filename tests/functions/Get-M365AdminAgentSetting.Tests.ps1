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

    It 'projects <Variant> collections as arrays' -ForEach @(
        @{ Variant = 'absent'; ExpectedCount = 0 }
        @{ Variant = 'null'; Roles = $null; Members = $null; ExpectedCount = 0 }
        @{ Variant = 'empty'; Roles = @(); Members = @(); ExpectedCount = 0 }
        @{ Variant = 'scalar'; Roles = 'Role1'; Members = @{ id = 'a' }; ExpectedCount = 1 }
        @{ Variant = 'singleton array'; Roles = @('Role1'); Members = @(@{ id = 'a' }); ExpectedCount = 1 }
        @{ Variant = 'multiple'; Roles = @('Role1', 'Role2'); Members = @(@{ id = 'a' }, @{ id = 'b' }); ExpectedCount = 2 }
    ) {
        $settings = @{ allowOrgWideSharing = @{}; metaOSCopilotExtensibilitySettings = @{} }
        if ($Variant -ne 'absent') {
            $settings.adminRoles = $Roles
            $settings.allowOrgWideSharing.members = $Members
            $settings.metaOSCopilotExtensibilitySettings.members = $Members
        }
        $payload = @{ settings = $settings } | ConvertTo-Json -Depth 10 | ConvertFrom-Json
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $payload } -ParameterFilter {
            $CacheKey -eq 'M365AdminAgentSetting:Settings'
        }

        $allowed = Get-M365AdminAgentSetting -Name AllowedAgentTypes
        $shared = Get-M365AdminAgentSetting -Name Sharing
        $user = Get-M365AdminAgentSetting -Name UserAccess
        foreach ($items in ($allowed.RequiredAdminRoles, $shared.Members, $user.Members)) {
            ($items -is [array]) | Should -BeTrue
            $items.Count | Should -Be $ExpectedCount
        }
        for ($i = 0; $i -lt $ExpectedCount; $i++) {
            $allowed.RequiredAdminRoles[$i] | Should -Be @('Role1', 'Role2')[$i]
            $shared.Members[$i].id | Should -Be @('a', 'b')[$i]
            $user.Members[$i].id | Should -Be @('a', 'b')[$i]
        }
        if ($Variant -eq 'null') {
            $raw = Get-M365AdminAgentSetting -Name Sharing -RawJson | ConvertFrom-Json
            ($null -eq $raw.settings.adminRoles) | Should -BeTrue
            ($null -eq $raw.settings.allowOrgWideSharing.members) | Should -BeTrue
            ($null -eq $raw.settings.metaOSCopilotExtensibilitySettings.members) | Should -BeTrue
        }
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
