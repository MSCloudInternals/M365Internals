Describe 'Set-M365AdminSecuritySetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                Existing = 'KeepMe'
                isEnabled = $false
                IsBingDataCollectionConsented = $true
                isEnabledInOrganization = $false
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'posts merged security payloads for post-backed routes' {
        Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $false } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/security/bingdatacollection'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/security/bingdatacollection' -and
            $Method -eq 'Post' -and
            $Body.IsBingDataCollectionConsented -eq $false -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'patches security defaults' {
        Set-M365AdminSecuritySetting -Name SecurityDefaults -Settings @{ isEnabled = $true } -Confirm:$false | Out-Null

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/identitysecurity/securitydefaults' -and
            $Method -eq 'Patch' -and
            $Body.isEnabled -eq $true -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'patches people-backed security toggles' {
        Set-M365AdminSecuritySetting -Name Pronouns -Settings @{ isEnabledInOrganization = $true } -Confirm:$false | Out-Null

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/fd/peopleadminservice/tenant-1234/settings/pronouns' -and
            $Method -eq 'Patch' -and
            $Body.isEnabledInOrganization -eq $true
        }
    }

    It 'skips the write, cache invalidation and readback under WhatIf even with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminSecuritySetting { throw 'Unexpected readback' }

        $result = Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $false } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminSecuritySetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminSecuritySetting {
            [pscustomobject]@{ IsBingDataCollectionConsented = $false }
        }

        $result = Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $false } -PassThru -Confirm:$false

        $result.IsBingDataCollectionConsented | Should -Be $false
        Should -Invoke Get-M365AdminSecuritySetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }
}