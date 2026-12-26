Describe 'Get-M365AdminPeopleSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'test-tenant' }
    }

    It 'keeps multiple properties and marks only the missing connector section unavailable' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            if ($Path -like '*/profilecard/properties') { 'first', 'second' }
        }

        $result = Get-M365AdminPeopleSetting -Force

        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.PeopleSetting.PersonInfoOnProfileCards'
        $result.ProfileCardProperties | Should -BeExactly @('first', 'second')
        $missing = $result.ConnectorProperties
        $missing.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $missing.Name | Should -BeExactly 'ConnectorProperties'
        $missing.Reason | Should -BeExactly 'TenantSpecific'
        $missing.Description | Should -BeExactly 'The People settings endpoint returned no data for this setting in the current tenant.'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/fd/peopleadminservice/test-tenant/profilecard/properties' -and
            $CacheKey -ceq 'M365AdminPeopleSetting:ProfileCardProperties' -and $Force -and $null -eq $Headers
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/fd/peopleadminservice/test-tenant/connectorProperties' -and
            $CacheKey -ceq 'M365AdminPeopleSetting:ConnectorProperties' -and $Force -and $null -eq $Headers
        }
    }

    It 'treats an enumerated empty response as missing' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { @() }

        $result = Get-M365AdminPeopleSetting -Name NamePronunciation -Raw
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Name | Should -BeExactly 'NamePronunciation'
    }

    It 'keeps a single empty string as a value in JSON' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { @('') }

        Get-M365AdminPeopleSetting -Name Pronouns -RawJson | Should -BeExactly '""'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/fd/peopleadminservice/test-tenant/settings/pronouns' -and
            $CacheKey -ceq 'M365AdminPeopleSetting:Pronouns' -and -not $Force
        }
    }

    It 'propagates a failed section read' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { throw 'Synthetic People failure' }

        { Get-M365AdminPeopleSetting -Name Pronouns } | Should -Throw 'Synthetic People failure'
    }
}
