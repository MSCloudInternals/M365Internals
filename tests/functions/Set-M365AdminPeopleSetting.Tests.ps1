Describe 'Set-M365AdminPeopleSetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                isEnabledInOrganization = $false
                Existing = 'KeepMe'
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'patches the selected people setting payload' {
        Set-M365AdminPeopleSetting -Name NamePronunciation -Settings @{ isEnabledInOrganization = $true } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq ('/fd/peopleadminservice/{0}/settings/namePronunciation' -f 'tenant-1234')
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/fd/peopleadminservice/tenant-1234/settings/namePronunciation' -and
            $Method -eq 'Patch' -and
            $Body.isEnabledInOrganization -eq $true -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'skips the write, cache invalidation and readback under WhatIf even with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminPeopleSetting { throw 'Unexpected readback' }

        $result = Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ isEnabledInOrganization = $true } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminPeopleSetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminPeopleSetting {
            [pscustomobject]@{ isEnabledInOrganization = $true }
        }

        $result = Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ isEnabledInOrganization = $true } -PassThru -Confirm:$false

        $result.isEnabledInOrganization | Should -Be $true
        Should -Invoke Get-M365AdminPeopleSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }
}