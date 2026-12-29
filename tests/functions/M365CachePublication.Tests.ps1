InModuleScope M365Internals {
    Describe 'Publication of in-flight cached reads' {
        BeforeAll {
            function Set-FixtureConnection([string]$Tenant) {
                $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
                foreach ($name in 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie', 's.AjaxSessionKey', 'x-portal-routekey') {
                    $session.Cookies.Add([Net.Cookie]::new($name, 'fixture', '/', 'admin.cloud.microsoft'))
                }
                $session.Cookies.Add([Net.Cookie]::new('s.UserTenantId', $Tenant, '/', 'admin.cloud.microsoft'))
                $session.Cookies.Add([Net.Cookie]::new('UserLoginRef', '%2Fhomepage', '/', 'admin.cloud.microsoft'))
                $null = Set-M365PortalConnectionSettings -WebSession $session -SkipValidation -SkipBootstrap
            }

            function Invoke-FixtureChange {
                switch ($Transition) {
                    'disconnect' { Disconnect-M365Portal; return }
                    'refresh' {
                        $previous = $script:m365PortalConnection
                        Update-M365PortalConnectionSettings
                        [object]::ReferenceEquals($previous, $script:m365PortalConnection) | Should -BeFalse
                        return
                    }
                    'same tenant' { Set-FixtureConnection $tenantA }
                    'other tenant' { Set-FixtureConnection $tenantB }
                    'tenant only' { $script:m365PortalConnection.TenantId = $tenantB }
                }

                foreach ($key in $Keys) {
                    $null = Set-M365Cache -CacheKey $key -Value 'replacement'
                }
                $script:m365PortalSession | Add-Member -NotePropertyName M365TokenRefreshSatisfiedUntilUtc -NotePropertyValue $refreshUntil -Force
                $script:m365PortalConnection.TokenRefreshSatisfiedUntilUtc = $refreshUntil
            }
        }

        BeforeEach {
            $tenantA = '11111111-1111-1111-1111-111111111111'
            $tenantB = '22222222-2222-2222-2222-222222222222'
            $refreshUntil = [datetime]::UtcNow.AddHours(2)
            Set-FixtureConnection $tenantA
            Mock Invoke-WebRequest {
                Invoke-FixtureChange
                $content = if ($Uri -like '*/Intune/devices') { '[{"DisplayName":"prior"}]' } else { '{"Marker":"prior"}' }
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $content }
            }
            Mock Invoke-RestMethod {
                Invoke-FixtureChange
                if ($Uri -like '*/getuseraccesstoken*') { return 'prior' }
                [pscustomobject]@{ Marker = 'prior'; responses = @() }
            }
            Mock Get-M365JwtTokenMetadata {
                [pscustomobject]@{ Source = 'prior'; ExpiresOnUtc = [datetime]::UtcNow.AddHours(1) }
            }
        }

        AfterEach { Disconnect-M365Portal }

        Context '<View>' -ForEach @(
            @{ View = 'Portal'; Keys = @('Fixture'); Read = { Get-M365AdminPortalData -Path '/fixture' -CacheKey Fixture } }
            @{ View = 'Directory'; Keys = @('M365AdminDirectorySyncError:List'); Read = { Get-M365AdminDirectorySyncError -Raw } }
            @{ View = 'Groups'; Keys = @('M365AdminGroup:Groups'); Read = { Get-M365AdminGroup -Raw } }
            @{ View = 'Intune'; Keys = @('M365AdminIntuneDevice:List'); Read = { Get-M365AdminIntuneDevice -Raw } }
            @{ View = 'Restore'; Keys = @('M365AdminEnhancedRestoreStatus', 'M365AdminEnhancedRestoreStatus:Raw'); Read = { Get-M365AdminEnhancedRestoreStatus -Raw -Force } }
            @{ View = 'Broker'; Keys = @('M365AdminAccessToken:GraphAT:main'); Read = { Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -Force } }
        ) {
            It 'discards the response after <Transition> without replay or changing replacement state' -ForEach @(
                @{ Transition = 'same tenant' }
                @{ Transition = 'other tenant' }
                @{ Transition = 'tenant only' }
                @{ Transition = 'disconnect' }
            ) {
                $output = [Collections.Generic.List[object]]::new()
                $failure = try { & $Read | ForEach-Object { $output.Add($_) } } catch { $_ }

                if ($Transition -eq 'disconnect') {
                    $script:m365CacheStore.Count | Should -Be 0
                    $script:m365PortalSession | Should -BeNullOrEmpty
                }
                else {
                    $script:m365CacheStore.Count | Should -Be $Keys.Count
                    foreach ($key in $Keys) {
                        (Get-M365Cache -CacheKey $key).Value | Should -BeExactly 'replacement'
                    }
                    $script:m365PortalSession.M365TokenMetadata | Should -BeNullOrEmpty
                    $script:m365PortalConnection.TokenMetadata | Should -BeNullOrEmpty
                    $script:m365PortalSession.M365TokenRefreshSatisfiedUntilUtc | Should -Be $refreshUntil
                    $script:m365PortalConnection.TokenRefreshSatisfiedUntilUtc | Should -Be $refreshUntil
                }
                $output.Count | Should -Be 0
                $failure.Exception.Message | Should -BeExactly 'The Microsoft 365 admin portal connection changed during the read. Verify the active connection or run Connect-M365Portal, then retry the command.'
                Should -Invoke Invoke-WebRequest -Times ([int]($View -in 'Portal', 'Groups', 'Intune')) -Exactly
                Should -Invoke Invoke-RestMethod -Times ([int]($View -in 'Directory', 'Restore', 'Broker')) -Exactly
            }

            It 'publishes after a normal same-session refresh' {
                $Transition = 'refresh'
                $generation = $script:m365PortalConnectionGeneration
                # The initial refresh resolves the tenant from the synthetic session.
                $script:m365PortalConnection.TenantId = $null
                (& $Read | ConvertTo-Json -Depth 6) | Should -Match 'prior'
                $script:m365PortalConnectionGeneration | Should -Be $generation
                foreach ($key in $Keys) {
                    (Get-M365Cache -CacheKey $key).TenantId | Should -Be $tenantA
                }
                if ($View -eq 'Broker') {
                    $script:m365PortalSession.M365TokenMetadata.Source | Should -Be 'prior'
                    $script:m365PortalConnection.TokenMetadata.Source | Should -Be 'prior'
                }
            }
        }

        It 'stops before caching the raw batch if disconnected while storing the summary' {
            $Transition = 'refresh'
            Mock Set-M365Cache {
                if ($CacheKey -eq 'M365AdminEnhancedRestoreStatus') { Disconnect-M365Portal }
            }
            { Get-M365AdminEnhancedRestoreStatus -Raw } | Should -Throw '*connection changed*retry*'
            Should -Invoke Set-M365Cache -Times 0 -Exactly -ParameterFilter { $CacheKey -eq 'M365AdminEnhancedRestoreStatus:Raw' }
        }

        It 'stops before caching the token if disconnected while applying freshness metadata' {
            $Transition = 'refresh'
            Mock Set-M365PortalConnectionFreshness {
                if ($TokenMetadata.Source -eq 'prior') { Disconnect-M365Portal }
            }
            { Get-M365AdminAccessToken -TokenType GraphAT } | Should -Throw '*connection changed*retry*'
            $script:m365CacheStore.Count | Should -Be 0
        }

        It 'preserves a transport warning and sanitized error when the connection is unchanged' {
            Mock Invoke-M365PortalRequest {
                Write-Warning 'Fixture warning'
                throw 'HTTP 403 private detail'
            }
            $failure = try {
                Get-M365AdminPortalData -Path '/fixture' -CacheKey Fixture -WarningVariable warnings -WarningAction SilentlyContinue
            } catch { $_ }
            $warnings.Message | Should -BeExactly 'Fixture warning'
            $failure.Exception.Message | Should -BeExactly 'Failed to retrieve M365 admin portal data for the requested endpoint. HTTP 403 (Forbidden).'
            $script:m365CacheStore.Count | Should -Be 0
        }
    }
}
