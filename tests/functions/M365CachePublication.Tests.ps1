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
                    'other tenant with failed dispatch' { Set-FixtureConnection $tenantB }
                    'tenant only' { $script:m365PortalConnection.TenantId = $tenantB }
                }

                foreach ($key in $Keys) {
                    $null = Set-M365Cache -CacheKey $key -Value 'replacement'
                }
                $script:m365PortalSession | Add-Member -NotePropertyName M365TokenRefreshSatisfiedUntilUtc -NotePropertyValue $refreshUntil -Force
                $script:m365PortalConnection.TokenRefreshSatisfiedUntilUtc = $refreshUntil
                if ($Transition -eq 'other tenant with failed dispatch') { throw 'Unauthorized private detail' }
            }
        }

        BeforeEach {
            $tenantA = '11111111-1111-1111-1111-111111111111'
            $tenantB = '22222222-2222-2222-2222-222222222222'
            $refreshUntil = [datetime]::UtcNow.AddHours(2)
            Set-FixtureConnection $tenantA
            Mock Invoke-M365PortalPostLandingBootstrap {}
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
            It 'stops after <Transition> without replay or changing replacement state' -ForEach @(
                @{ Transition = 'same tenant' }
                @{ Transition = 'other tenant' }
                @{ Transition = 'other tenant with failed dispatch' }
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
                $failure.FullyQualifiedErrorId | Should -BeExactly 'M365CacheReadConnectionChanged'
                $failure.Exception.Message | Should -BeExactly 'The Microsoft 365 admin portal connection changed during the read. Verify the active connection or run Connect-M365Portal, then retry the command.'
                Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 0 -Exactly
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

        # Seed both the interrupted key and the next key a continued -Force read would clear.
        It 'stops <View> at the optional read without returning a partial result or continuing' -ForEach @(
            @{
                View = 'Copilot overview security'; Read = { Get-M365AdminCopilotOverview Security -Force }
                Endpoint = '*/getNexusBootInfo'; Requests = 1
                Keys = @('M365AdminCopilotOverview:PurviewBootInfo', 'M365AdminCopilotOverview:PurviewRoles')
            }
            @{
                View = 'Agent templates'; Read = { Get-M365AdminAgentSetting Templates -Force }
                Endpoint = '*/getagenttemplates'; Requests = 1
                Keys = @('M365AdminAgentSetting:Templates', 'M365AdminAgentSetting:TemplatePolicies')
            }
            @{
                View = 'Copilot settings shared section'; Read = { Get-M365AdminCopilotSetting -Force }
                Endpoint = '*/securitycopilot/auth'; Requests = 3
                Keys = @('M365AdminCopilotSetting:SecurityCopilotAuth', 'M365AdminCopilotSetting:AzureSubscriptions')
            }
            @{
                View = 'Copilot settings nested audit'; Read = { Get-M365AdminCopilotSetting Optimize -Force }
                Endpoint = '*/adtsch/AuditEnabled'; Requests = 6
                Keys = @('M365AdminCopilotSetting:AuditEnabled', 'M365AdminCopilotSetting:AIBaselineSummary')
            }
            @{
                View = 'Tenant collaboration'; Read = { Get-M365AdminTenantRelationship MultiTenantCollaboration -Force }
                Endpoint = '*/tenantRelationships/multiTenantOrganization'; Requests = 1
                Keys = @('M365AdminTenantRelationship:MultiTenantOrganization', 'M365AdminTenantRelationship:Tenants')
            }
            @{
                View = 'User-owned apps'; Read = { Get-M365AdminUserOwnedAppSetting -Force }
                Endpoint = '*/settings/apps/store'; Requests = 1
                Keys = @('M365AdminUserOwnedAppSetting:StoreAccess', 'M365AdminUserOwnedAppSetting:InAppPurchasesAllowed')
            }
            @{
                View = 'Copilot connector gallery state'; Read = { Get-M365AdminCopilotConnector -Force }
                Endpoint = '*/fd/ssms/*'; Requests = 3
                Keys = @('M365AdminCopilotConnector:GallerySettings', 'M365AdminCopilotConnector:Summary')
            }
        ) {
            $Transition = 'other tenant'
            Mock Invoke-WebRequest {
                if ($Uri -like $Endpoint -and $script:m365PortalConnection.TenantId -eq $tenantA) { Invoke-FixtureChange }
                $content = if ($Uri -like '*/connections/v2*') { '{"connections":[{"connectionId":"prior"}]}' } else { '{"Marker":"prior"}' }
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $content }
            }

            $output = [Collections.Generic.List[object]]::new()
            $failure = try { & $Read | ForEach-Object { $output.Add($_) } } catch { $_ }

            $failure.FullyQualifiedErrorId | Should -BeExactly 'M365CacheReadConnectionChanged'
            $output.Count | Should -Be 0
            Should -Invoke Invoke-WebRequest -Exactly -Times $Requests
            Should -Invoke Invoke-RestMethod -Exactly -Times 0
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
            $script:m365CacheStore.Count | Should -Be $Keys.Count
            foreach ($key in $Keys) {
                (Get-M365Cache -CacheKey $key -TenantId $tenantB).Value | Should -BeExactly 'replacement'
            }
        }

        It 'stops the aggregate when its <Section> refresh changes connection (throws = <Throws>)' -ForEach @(
            foreach ($throws in $false, $true) {
                @{
                    Section = 'overview'; Throws = $throws; Requests = 1
                    Read = { Get-M365AdminCopilotOverview Security -Force }
                    Keys = @('M365AdminCopilotOverview:PurviewRoles', 'M365AdminCopilotOverview:PurviewSettings')
                }
                @{
                    Section = 'nested audit tenant'; Throws = $throws; Requests = 5
                    Read = { Get-M365AdminCopilotSetting Optimize -Force }
                    Keys = @('M365AdminCopilotSetting:AuditEnabled', 'M365AdminCopilotSetting:AIBaselineSummary')
                }
            }
        ) {
            $Transition = 'other tenant'
            $state = @{ SectionsRead = 0 }
            Mock Invoke-WebRequest {
                $state.SectionsRead++
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = '{}' }
            }
            Mock Update-M365PortalConnectionSettings {
                if ($state.SectionsRead -eq $Requests -and $script:m365PortalConnection.TenantId -eq $tenantA) {
                    Invoke-FixtureChange
                    if ($Throws) { throw 'Connection changed during validation.' }
                }
            }

            { & $Read } | Should -Throw -ErrorId M365CacheReadConnectionChanged
            Should -Invoke Invoke-WebRequest -Exactly -Times $Requests
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
            $script:m365CacheStore.Count | Should -Be $Keys.Count
            foreach ($key in $Keys) {
                (Get-M365Cache -CacheKey $key -TenantId $tenantB).Value | Should -BeExactly 'replacement'
            }
        }

        It 'stops before Graph dispatch if its refresh replaces the connection' {
            $Transition = 'other tenant'
            $Keys = @('M365AdminEnhancedRestoreStatus', 'M365AdminEnhancedRestoreStatus:Raw')
            $state = @{ Refreshes = 0 }
            Mock Update-M365PortalConnectionSettings {
                if (++$state.Refreshes -eq 2) { Invoke-FixtureChange }
            }

            { Get-M365AdminEnhancedRestoreStatus -Force } | Should -Throw -ErrorId M365CacheReadConnectionChanged
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            $script:m365CacheStore.Count | Should -Be $Keys.Count
            foreach ($key in $Keys) {
                (Get-M365Cache -CacheKey $key -TenantId $tenantB).Value | Should -BeExactly 'replacement'
            }
        }

        Context 'Public fallback and recovery paths' {
            BeforeAll {
                function Assert-ReplacementCache {
                    # Reject extra entries too, including dynamically keyed queries.
                    $script:m365CacheStore.Count | Should -Be $Keys.Count
                    foreach ($key in $Keys) {
                        (Get-M365Cache -CacheKey $key -TenantId $tenantB).Value | Should -BeExactly 'replacement'
                    }
                }
            }

            BeforeEach {
                $Transition = 'other tenant'
                $Keys = @(
                    'M365AdminSearchSetting:Configurations'
                    'M365AdminSearchSetting:ConfigurationSettings'
                    'M365AdminAccessToken:SharePoint'
                    'M365AdminBrandCenterSetting:Configuration'
                )
                $json = @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = '{"Marker":"prior"}' }
                $shell = @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'text/html' }; Content = '<html>private detail</html>' }
            }

            It 'stops <View> at the changed connection without fallback or recovery' -ForEach @(
                @{ View = 'Configurations success'; Read = { Get-M365AdminSearchSetting Configurations -Force } }
                @{ View = 'Configurations error'; Read = { Get-M365AdminSearchSetting Configurations -Force }; Failure = 'Unauthorized' }
                @{ View = 'Configurations HTML'; Read = { Get-M365AdminSearchSetting Configurations -Force }; Failure = 'HTML' }
                @{ View = 'News'; Read = { Get-M365AdminSearchSetting News -Force } }
                @{ View = 'First run'; Read = { Get-M365AdminSearchSetting FirstRunExperience -Force } }
                @{ View = 'Qnas'; Read = { Get-M365AdminSearchSetting Qnas -Force }; Failure = 'Unauthorized' }
                @{ View = 'Grouped Search'; Read = { Get-M365AdminSearchAndIntelligenceSetting -Force } }
                @{ View = 'Named Search'; Read = { Get-M365AdminSearchAndIntelligenceSetting Configurations -Force } }
                @{ View = 'Usage analytics'; Read = { Get-M365AdminSearchAndIntelligenceSetting Insights -Force } }
                @{ View = 'BrandCenter token'; Read = { Get-M365AdminBrandCenterSetting -Force } }
                @{ View = 'BrandCenter token error'; Read = { Get-M365AdminBrandCenterSetting -Force }; Failure = 'Unauthorized' }
            ) {
                Mock Invoke-WebRequest {
                    Invoke-FixtureChange
                    if ($Failure -eq 'Unauthorized') { throw 'Unauthorized private detail' }
                    if ($Failure -eq 'HTML') { return $shell }
                    $json
                }
                Mock Invoke-RestMethod {
                    Invoke-FixtureChange
                    if ($Failure) { throw 'private detail' }
                    'prior'
                }
                { & $Read } | Should -Throw -ErrorId M365CacheReadConnectionChanged
                $broker = $View -like 'BrandCenter*'
                Should -Invoke Invoke-RestMethod -Exactly -Times ([int]$broker)
                Should -Invoke Invoke-WebRequest -Exactly -Times ([int](-not $broker))
                Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
                Should -Invoke Get-M365JwtTokenMetadata -Exactly -Times 0
                Assert-ReplacementCache
            }

            It 'propagates replacement during the inventory fallback itself' {
                Mock Invoke-WebRequest -ParameterFilter { $Uri -like '*/configurations' } { throw 'HTTP 404' }
                { Get-M365AdminSearchSetting Configurations -Force } | Should -Throw -ErrorId M365CacheReadConnectionChanged
                Should -Invoke Invoke-WebRequest -Exactly -Times 2
                Assert-ReplacementCache
            }

            It 'stops after replacement on the one permitted retry' {
                $state = @{ Attempts = 0 }
                Mock Invoke-WebRequest {
                    if (++$state.Attempts -eq 1) { return $shell }
                    Invoke-FixtureChange
                    throw 'Unauthorized private detail'
                }
                { Get-M365AdminSearchSetting Configurations -Force } | Should -Throw -ErrorId M365CacheReadConnectionChanged
                Should -Invoke Invoke-WebRequest -Exactly -Times 2
                Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 1
                Assert-ReplacementCache
            }

            It 'stops on replacement at <Stage> during <Mode> recovery (step throws = <Throws>)' -ForEach @(
                @{ Stage = 'internal refresh'; Mode = 'proactive'; Throws = $false; Updates = 2 }
                @{ Stage = 'bootstrap'; Mode = 'proactive'; Throws = $true; Updates = 2 }
                @{ Stage = 'bootstrap'; Mode = 'reactive'; Throws = $false; Updates = 2 }
                @{ Stage = 'recovery refresh'; Mode = 'reactive'; Throws = $true; Updates = 3 }
                @{ Stage = 'recovery refresh'; Mode = 'proactive'; Throws = $false; Updates = 3 }
            ) {
                $state = @{ Updates = 0 }
                $script:m365PortalConnection.TokenFreshUntilUtc = [datetime]::UtcNow.AddMinutes(1)
                Mock Test-M365PortalConnectionNeedsRefresh { $Mode -eq 'proactive' }
                Mock Invoke-WebRequest { throw 'Unauthorized private detail' }
                Mock Invoke-M365PortalPostLandingBootstrap {
                    if ($Stage -eq 'bootstrap') {
                        Invoke-FixtureChange
                        if ($Throws) { throw 'private detail' }
                    }
                }
                Mock Update-M365PortalConnectionSettings {
                    $state.Updates++
                    if ($Stage -ne 'bootstrap' -and $state.Updates -eq $Updates) {
                        Invoke-FixtureChange
                        if ($Throws) { throw 'private detail' }
                    }
                }
                { Get-M365AdminSearchSetting Configurations -Force } | Should -Throw -ErrorId M365CacheReadConnectionChanged
                Should -Invoke Invoke-WebRequest -Exactly -Times ([int]($Mode -eq 'reactive'))
                Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times ([int]($Stage -ne 'internal refresh'))
                Should -Invoke Update-M365PortalConnectionSettings -Exactly -Times $Updates
                $script:m365PortalConnection.TokenRefreshSatisfiedUntilUtc | Should -Be $refreshUntil
                Assert-ReplacementCache
            }

            It 'still recovers once from <_> on an unchanged connection' -ForEach 'Unauthorized', 'HTML' {
                $firstResponse = $_
                $state = @{ Attempts = 0 }
                Mock Invoke-WebRequest {
                    if (++$state.Attempts -eq 1) {
                        if ($firstResponse -eq 'Unauthorized') { throw 'Unauthorized private detail' }
                        return $shell
                    }
                    $json
                }
                (Get-M365AdminSearchSetting Configurations -Force).Marker | Should -Be 'prior'
                Should -Invoke Invoke-WebRequest -Exactly -Times 2
                Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 1
                (Get-M365Cache -CacheKey 'M365AdminSearchSetting:Configurations').Value.Marker | Should -Be 'prior'
            }

            It 'still falls back to the Search inventory on an unchanged connection' {
                Mock Invoke-WebRequest {
                    if ($Uri -like '*/configurations') { throw 'HTTP 404' }
                    $json.Content = '{"Settings":[{"SettingName":"fixture"}]}'
                    $json
                }
                (Get-M365AdminSearchSetting Configurations -Force).Status | Should -Be 'Fallback'
                Should -Invoke Invoke-WebRequest -Exactly -Times 2
            }

            It 'still uses cookie-only BrandCenter headers after an ordinary broker error' {
                Mock Invoke-RestMethod { throw 'private detail' }
                Mock Invoke-WebRequest { $json }
                (Get-M365AdminBrandCenterSetting Configuration -Force -Raw).Marker | Should -Be 'prior'
                Should -Invoke Invoke-WebRequest -Exactly -Times 1 -ParameterFilter { -not $Headers.ContainsKey('Authorization') }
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
