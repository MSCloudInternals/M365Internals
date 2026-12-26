Describe 'Set-M365AdminMicrosoft365GroupSetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                AllowGuestAccess = $true
                Existing = 'KeepMe'
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'posts the guest access payload to the Microsoft 365 Groups route' {
        Set-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Settings @{ AllowGuestAccess = $false } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/security/o365guestuser'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/security/o365guestuser' -and
            $Method -eq 'Post' -and
            $Body.AllowGuestAccess -eq $false -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'skips the write, cache invalidation and readback under WhatIf even with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminMicrosoft365GroupSetting { throw 'Unexpected readback' }

        $result = Set-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Settings @{ AllowGuestAccess = $false } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminMicrosoft365GroupSetting {
            [pscustomobject]@{ AllowGuestAccess = $false }
        }

        $result = Set-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Settings @{ AllowGuestAccess = $false } -PassThru -Confirm:$false

        $result.AllowGuestAccess | Should -Be $false
        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }
}