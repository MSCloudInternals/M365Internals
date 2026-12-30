InModuleScope M365Internals {
    Describe 'Module data cache policy' {
        BeforeEach {
            $before = @{
                Minutes = $script:m365DataCacheMinutes
                Store = $script:m365CacheStore
                Prune = $script:m365CacheNextPruneAt
                Context = $script:m365SettingsReadbackContext
            }
            $script:m365SettingsReadbackContext = $null
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Marker = 1 } }
        }

        AfterEach {
            $script:m365DataCacheMinutes = $before.Minutes
            $script:m365CacheStore = $before.Store
            $script:m365CacheNextPruneAt = $before.Prune
            $script:m365SettingsReadbackContext = $before.Context
        }

        It 'expires HomeData and ShellInfo after <Minutes> minutes' -ForEach @(
            @{ Minutes = 1 }
            @{ Minutes = 30 }
            @{ Minutes = 1440 }
        ) {
            $time = @{ Now = [datetime]'2040-01-01' }
            Mock Get-Date { $time.Now }
            Set-M365DataCachePolicy -Minutes $Minutes -Confirm:$false
            foreach ($command in 'Get-M365AdminHomeData','Get-M365AdminShellInfo') {
                (& $command -Raw).Marker | Should -Be 1
            }
            $time.Now = $time.Now.AddMinutes($Minutes).AddTicks(-1)
            $null = Get-M365AdminHomeData
            $null = Get-M365AdminShellInfo
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
            $time.Now = $time.Now.AddTicks(1)
            $null = Get-M365AdminHomeData
            $null = Get-M365AdminShellInfo
            Should -Invoke Invoke-M365PortalRequest -Times 4 -Exactly
        }

        It 'rejects invalid input before changing the preference or evicting entries' {
            $null = Set-M365Cache -CacheKey fixture -Value 1
            foreach ($bad in $null, $false, $true, '', '0', 0.0, 1.5, -1, 1441, [uint64]::MaxValue, @(1,2)) {
                { Set-M365DataCachePolicy -Minutes $bad } | Should -Throw
            }
            { Set-M365DataCachePolicy } | Should -Throw
            { Set-M365DataCachePolicy -Reset:$false } | Should -Throw
            { Set-M365DataCachePolicy -Reset -Minutes 0 } | Should -Throw
            (Get-M365Cache -CacheKey fixture).Value | Should -Be 1
            $script:m365DataCacheMinutes | Should -Be 15
        }

        It 'leaves entries intact for previews and the same effective duration, then resets to 15' {
            Set-M365DataCachePolicy -Minutes 30
            $null = Set-M365Cache -CacheKey fixture -Value 1
            Set-M365DataCachePolicy -Minutes 0 -WhatIf
            Set-M365DataCachePolicy -Reset -WhatIf
            Set-M365DataCachePolicy -Minutes 30
            (Get-M365Cache -CacheKey fixture).Value | Should -Be 1
            $script:m365DataCacheMinutes | Should -Be 30
            Set-M365DataCachePolicy -Reset
            Get-M365Cache -CacheKey fixture | Should -BeNullOrEmpty
            $entry = Set-M365Cache -CacheKey fixture -Value 2
            ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be 15
        }

        It 'invalidates only data across tenant scopes even when the names suggest the opposite' {
            $generation = $script:m365PortalConnectionGeneration
            foreach ($tenant in 'first','second') {
                $null = Set-M365Cache -CacheKey 'M365AdminAccessToken:fixture' -TenantId $tenant -Value 1
                $null = Set-M365Cache -CacheKey other -TenantId $tenant -Value 2 -BrokerTTLMinutes 4
            }
            $script:m365CacheStore['legacy'] = [pscustomobject]@{ Value = 3 }
            $original = $script:m365CacheStore['first::other']
            Set-M365DataCachePolicy -Minutes 0
            $script:m365CacheStore.Count | Should -Be 2
            foreach ($tenant in 'first','second') {
                (Get-M365Cache -CacheKey other -TenantId $tenant).Value | Should -Be 2
            }
            $broker = Set-M365Cache -CacheKey newer -Value 3 -BrokerTTLMinutes 6
            ($broker.NotValidAfter - $broker.CachedAt).TotalMinutes | Should -Be 6
            Set-M365DataCachePolicy -Reset
            [object]::ReferenceEquals($original, $script:m365CacheStore['first::other']) | Should -BeTrue
            $script:m365PortalConnectionGeneration | Should -Be $generation
        }

        It 'skips disabled lookups and writes before copying' {
            Set-M365DataCachePolicy -Minutes 0
            $script:m365CacheStore['first::fixture'] = [pscustomobject]@{
                Value = 1
                NotValidAfter = (Get-Date).ToUniversalTime().AddHours(1)
            }
            Mock Copy-M365CacheValue { throw 'unexpected copy' }
            Get-M365Cache -TenantId first -CacheKey fixture | Should -BeNullOrEmpty
            Set-M365Cache -CacheKey another -Value 2 | Should -BeNullOrEmpty
            Should -Invoke Copy-M365CacheValue -Exactly -Times 0
        }

        It 'preserves dispatch and guarded readback while disabled' {
            Set-M365DataCachePolicy -Minutes 0
            $null = Get-M365AdminHomeData
            $null = Get-M365AdminHomeData
            $script:m365SettingsReadbackContext = @{ Synthetic = $true }
            Mock Assert-M365AdminSettingsReadback {}
            (Get-M365AdminPortalData -Path '/fixture' -CacheKey fixture).Marker | Should -Be 1
            Should -Invoke Assert-M365AdminSettingsReadback -Exactly -Times 1
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3
            $script:m365CacheStore.Count | Should -Be 0
        }

        It 'applies the policy in effect at publication after a change during dispatch' {
            Mock Invoke-M365PortalRequest {
                Set-M365DataCachePolicy -Minutes $newMinutes
                [pscustomobject]@{ Marker = 1 }
            }
            $newMinutes = 30
            (Get-M365AdminPortalData -Path '/fixture' -CacheKey fixture).Marker | Should -Be 1
            $entry = Get-M365Cache -CacheKey fixture
            ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be 30
            $newMinutes = 0
            (Get-M365AdminPortalData -Path '/fixture' -CacheKey fixture -Force).Marker | Should -Be 1
            $script:m365CacheStore.Count | Should -Be 0
        }

        It 'uses the current duration if policy changes inside the cache copy at <NewDuration> minutes' -ForEach @(
            @{ NewDuration = 0 }
            @{ NewDuration = 90 }
        ) {
            Mock Copy-M365CacheValue {
                Set-M365DataCachePolicy -Minutes $NewDuration
                $Value
            }
            $null = Set-M365Cache -CacheKey fixture -Value 1 -TenantId first
            if ($NewDuration -eq 0) {
                $script:m365CacheStore.Count | Should -Be 0
            }
            else {
                $entry = $script:m365CacheStore['first::fixture']
                ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be $NewDuration
            }
        }

        It 'uses the module policy for direct readers and keeps group pages separate' {
            Mock Invoke-M365PortalRequest { @{ Content = '[{"Marker":1}]' } }
            Mock Invoke-M365AdminRestMethod { [pscustomobject]@{ Marker = 1 } }
            Set-M365DataCachePolicy -Minutes 3
            $null = Get-M365AdminIntuneDevice -Raw
            $null = Get-M365AdminDirectorySyncError -Raw
            $null = Get-M365AdminGroup -Raw
            $null = Get-M365AdminGroup -Raw -PageToken 'page-two'
            $script:m365CacheStore.Count | Should -Be 4
            foreach ($entry in $script:m365CacheStore.Values) {
                ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be 3
            }
            Set-M365DataCachePolicy -Minutes 0
            $null = Get-M365AdminIntuneDevice -Raw
            $null = Get-M365AdminDirectorySyncError -Raw
            $null = Get-M365AdminGroup -Raw
            $script:m365CacheStore.Count | Should -Be 0
            Should -Invoke Invoke-M365PortalRequest -Times 5 -Exactly
            Should -Invoke Invoke-M365AdminRestMethod -Times 2 -Exactly
        }

        It 'applies the same override to both Restore entries and skips publication when disabled' {
            Mock Invoke-M365AdminGraphRequest { [pscustomobject]@{ responses = @() } }
            Set-M365DataCachePolicy -Minutes 2
            $null = Get-M365AdminEnhancedRestoreStatus
            foreach ($key in 'M365AdminEnhancedRestoreStatus','M365AdminEnhancedRestoreStatus:Raw') {
                $entry = Get-M365Cache -CacheKey $key
                ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be 2
            }
            Set-M365DataCachePolicy -Minutes 0
            $null = Get-M365AdminEnhancedRestoreStatus -Raw
            $null = Get-M365AdminEnhancedRestoreStatus
            Should -Invoke Invoke-M365AdminGraphRequest -Exactly -Times 3
            $script:m365CacheStore.Count | Should -Be 0
        }
    }
}
