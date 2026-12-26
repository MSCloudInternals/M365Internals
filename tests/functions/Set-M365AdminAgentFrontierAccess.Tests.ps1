Describe 'Set-M365AdminAgentFrontierAccess' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                PolicyConfigurationId = 'policy-123'
                FrontierPolicy = 1
                GroupIds = $null
                UserIds = $null
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'posts a merged Frontier access payload to the policy endpoint' {
        Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = 0 } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/frontier/access'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/company/frontier/access' -and
            $Method -eq 'Post' -and
            $Body.PolicyConfigurationId -eq 'policy-123' -and
            $Body.FrontierPolicy -eq 0
        }

        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-1234'
        }
    }

    It 'skips the write, cache invalidation and readback under WhatIf even with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminAgentFrontierAccess { throw 'Unexpected readback' }

        $result = Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = 0 } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminAgentFrontierAccess -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed data when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminAgentFrontierAccess {
            [pscustomobject]@{ FrontierPolicy = 0 }
        }

        $result = Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = 0 } -PassThru -Confirm:$false

        $result.FrontierPolicy | Should -Be 0
        Should -Invoke Get-M365AdminAgentFrontierAccess -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }
}