Describe 'Set-M365AdminCompanySetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                Existing = 'KeepMe'
                Enabled  = $false
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'posts merged company payloads for post-backed routes' {
        Set-M365AdminCompanySetting -Name Profile -Settings @{
            Enabled = $true
            Added   = 'NewValue'
        } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/Settings/company/profile'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/Settings/company/profile' -and
            $Method -eq 'Post' -and
            $Body.Enabled -eq $true -and
            $Body.Existing -eq 'KeepMe' -and
            $Body.Added -eq 'NewValue'
        }

        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-1234'
        }
    }

    It 'uses put for theme-backed routes' {
        Set-M365AdminCompanySetting -Name Theme -Settings @{ Enabled = $true } -Confirm:$false | Out-Null

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/Settings/company/theme/v2' -and
            $Method -eq 'Put' -and
            $Body.Enabled -eq $true -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'previews the documented Profile change against a fresh baseline without submitting it' {
        $preview = Get-M365AdminCommandCatalog -CmdletName '*CompanySetting' |
            Where-Object { $_.SupportsWhatIf -and $_.NameValues -contains 'Profile' }
        $preview.Cmdlet | Should -BeExactly 'Set-M365AdminCompanySetting'

        Set-M365AdminCompanySetting -Name Profile -Settings @{ Name = 'Contoso' } -WhatIf

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/Settings/company/profile'
        }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'skips the write, cache invalidation and readback under WhatIf even with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminCompanySetting { throw 'Unexpected readback' }

        $result = Set-M365AdminCompanySetting -Name HelpDesk -Settings @{ Enabled = $true } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminCompanySetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminCompanySetting {
            [pscustomobject]@{ Enabled = $true }
        }

        $result = Set-M365AdminCompanySetting -Name HelpDesk -Settings @{ Enabled = $true } -PassThru -Confirm:$false

        $result.Enabled | Should -Be $true
        Should -Invoke Get-M365AdminCompanySetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }
}