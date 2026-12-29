InModuleScope M365Internals {
    Describe 'Disconnect-M365Portal' {
        BeforeEach {
            Mock Invoke-WebRequest { throw 'Unexpected network request' }
            Mock Invoke-RestMethod { throw 'Unexpected network request' }
            Mock Invoke-M365BrowserAuthentication { throw 'Unexpected authentication' }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365PortalHeaders = $null
            $script:m365PortalConnection = $null
            $script:m365PortalRetainedProfilePath = $null
            $script:m365PortalConnectionGeneration = $null
            $script:m365CacheStore = $null
            $script:m365CacheNextPruneAt = $null
        }

        It 'releases the active session, all cache scopes and the old generation while preserving caller-owned state' {
            $profilePath = Join-Path $TestDrive 'retained-profile'
            $null = New-Item -Path $profilePath -ItemType Directory
            $profileFile = Join-Path $profilePath 'fixture.txt'
            Set-Content -LiteralPath $profileFile -Value 'keep'
            $tenant = '11111111-1111-1111-1111-111111111111'
            $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            foreach ($name in 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie', 's.AjaxSessionKey') {
                $session.Cookies.Add([Net.Cookie]::new($name, 'fixture', '/', 'admin.cloud.microsoft'))
            }
            $session.Cookies.Add([Net.Cookie]::new('s.UserTenantId', $tenant, '/', 'admin.cloud.microsoft'))
            $null = Set-M365PortalConnectionSettings -WebSession $session -RetainedProfilePath $profilePath -SkipValidation -SkipBootstrap
            $generation = $script:m365PortalConnectionGeneration
            $null = Set-M365Cache -CacheKey 'ShellInfo' -Value 'old' -TTLMinutes 15
            $otherTenant = '22222222-2222-2222-2222-222222222222'
            $null = Set-M365Cache -CacheKey 'ShellInfo' -Value 'other' -TTLMinutes 15 -TenantId $otherTenant

            Test-M365PortalConnectionGeneration -Generation $generation -TenantId $tenant | Should -BeTrue
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
            $script:m365CacheStore.Count | Should -Be 2

            @(Disconnect-M365Portal -ErrorAction Stop).Count | Should -Be 0

            $status = Get-M365PortalConnectionStatus
            $status.ConnectionPresent | Should -BeFalse
            $status.RetainedBrowserProfile | Should -BeFalse
            $script:m365PortalSession | Should -BeNullOrEmpty
            $script:m365PortalHeaders | Should -BeNullOrEmpty
            $script:m365PortalConnection | Should -BeNullOrEmpty
            $script:m365PortalRetainedProfilePath | Should -BeNullOrEmpty
            $script:m365CacheStore.Count | Should -Be 0
            $script:m365CacheNextPruneAt | Should -BeNullOrEmpty
            Test-M365PortalConnectionGeneration -Generation $generation -TenantId $tenant | Should -BeFalse
            { Get-M365AdminShellInfo } | Should -Throw '*Run Connect-M365Portal first*'
            Get-Content -LiteralPath $profileFile | Should -BeExactly 'keep'
            $session.Cookies.Count | Should -Be 5

            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0 -Exactly
            Mock Invoke-M365PortalPostLandingBootstrap {}
            $null = Connect-M365Portal -WebSession $session -SkipValidation
            (Get-M365PortalConnectionStatus).ConnectionPresent | Should -BeTrue
            Test-M365PortalConnectionGeneration -Generation $generation -TenantId $tenant | Should -BeFalse
            Test-M365PortalConnectionGeneration -Generation $script:m365PortalConnectionGeneration -TenantId $tenant | Should -BeTrue
        }

        It 'can be run repeatedly without an active connection' {
            $script:m365PortalSession = $script:m365PortalConnection = $null
            $script:m365PortalConnectionGeneration = $null
            Test-M365PortalConnectionGeneration -Generation ([guid]::NewGuid()) -ErrorAction Stop | Should -BeFalse
            @(Disconnect-M365Portal -ErrorAction Stop).Count | Should -Be 0
            $disconnectedGeneration = $script:m365PortalConnectionGeneration

            @(Disconnect-M365Portal -ErrorAction Stop).Count | Should -Be 0
            $script:m365PortalConnectionGeneration | Should -Be $disconnectedGeneration
            Test-M365PortalConnectionGeneration -Generation ([guid]::Empty) | Should -BeFalse
            (Get-M365PortalConnectionStatus).ConnectionPresent | Should -BeFalse
        }
    }
}
