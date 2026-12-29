InModuleScope M365Internals {
    Describe 'M365 portal cache bypass' {
        BeforeEach {
            Clear-M365Cache -All
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ source = 'transport' } }
            Mock Invoke-M365AdminGraphRequest { [pscustomobject]@{ responses = @() } }
        }

        AfterEach {
            $script:m365SettingsReadbackContext = $null
            Clear-M365Cache -All
        }

        It 'clears the cached portal value without reading it before a failed Force refresh' {
            $null = Set-M365Cache -CacheKey 'BypassFixture' -Value @{ source = 'cache' }
            Mock Get-M365Cache {}
            Mock Invoke-M365PortalRequest { throw 'Synthetic failure' }

            { Get-M365AdminPortalData -Path '/fixture' -CacheKey 'BypassFixture' -Force } | Should -Throw
            Should -Invoke Get-M365Cache -Times 0 -Exactly
            $script:m365CacheStore.Count | Should -Be 0
        }

        It 'reads and validates pinned readback data without copying the previous cache value' {
            $null = Set-M365Cache -CacheKey 'BypassFixture' -Value @{ source = 'cache' }
            $script:m365SettingsReadbackContext = @{ Synthetic = $true }
            Mock Assert-M365AdminSettingsReadback {}
            Mock Get-M365Cache {}

            $result = Get-M365AdminPortalData -Path '/fixture' -CacheKey 'BypassFixture'
            $result.source | Should -BeExactly 'transport'
            Should -Invoke Get-M365Cache -Times 0 -Exactly
            Should -Invoke Assert-M365AdminSettingsReadback -Times 1 -Exactly
        }

        It 'clears both Enhanced Restore cache modes without reading either before a failed Force refresh' {
            $null = Get-M365AdminEnhancedRestoreStatus
            Mock Get-M365Cache {}
            Mock Invoke-M365AdminGraphRequest { throw 'Synthetic failure' }

            { Get-M365AdminEnhancedRestoreStatus -Force -Raw } | Should -Throw
            Should -Invoke Get-M365Cache -Times 0 -Exactly
            $script:m365CacheStore.Count | Should -Be 0
        }
    }
}
