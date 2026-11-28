Describe 'Set-M365AdminMicrosoft365GroupSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminMicrosoft365GroupSetting {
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

        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'GuestAccess' -and $Raw.IsPresent -and -not $Force.IsPresent
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/security/o365guestuser' -and
            $Method -eq 'Post' -and
            $Body.AllowGuestAccess -eq $false -and
            $Body.Existing -eq 'KeepMe'
        }
    }

    It 'returns refreshed data when PassThru is used' {
        $script:getCallCount = 0
        Mock -ModuleName M365Internals Get-M365AdminMicrosoft365GroupSetting {
            $script:getCallCount++
            if ($script:getCallCount -eq 1) {
                [pscustomobject]@{ AllowGuestAccess = $true }
            }
            else {
                [pscustomobject]@{ AllowGuestAccess = $false }
            }
        }

        $result = Set-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Settings @{ AllowGuestAccess = $false } -PassThru -Confirm:$false

        $result.AllowGuestAccess | Should -Be $false
        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 2 -Exactly
        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Raw.IsPresent }
        Should -Invoke Get-M365AdminMicrosoft365GroupSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { -not $Raw.IsPresent }
    }
}