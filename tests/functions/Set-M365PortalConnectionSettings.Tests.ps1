InModuleScope M365Internals {
    Describe 'Set-M365PortalConnectionSettings' {
        BeforeEach {
            Set-Variable -Scope Script -Name m365PortalSession -Value $null
            Set-Variable -Scope Script -Name m365PortalHeaders -Value $null
            Set-Variable -Scope Script -Name m365PortalConnection -Value $null
            $script:m365CacheStore = @{}

            $script:classicModernProbeCount = 0
            $script:newTestPortalWebSession = {
                param (
                    [string]$TenantId = '11111111-1111-1111-1111-111111111111',
                    [switch]$WithoutAjaxSessionKey
                )

                $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()

                $cookies = @(
                    [System.Net.Cookie]::new('RootAuthToken', 'root-auth', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('SPAAuthCookie', 'spa-auth', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('OIDCAuthCookie', 'oidc-auth', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('s.SessID', 'session-123', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('s.UserTenantId', $TenantId, '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('s.userid', 'admin%40contoso.com', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('x-portal-routekey', 'route-key', '/', 'admin.cloud.microsoft'),
                    [System.Net.Cookie]::new('UserLoginRef', '%2Fhomepage', '/', 'admin.cloud.microsoft')
                )

                if (-not $WithoutAjaxSessionKey) {
                    $cookies += [System.Net.Cookie]::new('s.AjaxSessionKey', 'ajax-session', '/', 'admin.cloud.microsoft')
                }

                foreach ($cookie in $cookies) {
                    $session.Cookies.Add($cookie)
                }

                return $session
            }

            Mock Get-M365PortalContextHeaders { @{} }
        }

        AfterEach {
            Set-Variable -Scope Script -Name m365PortalSession -Value $null
            Set-Variable -Scope Script -Name m365PortalHeaders -Value $null
            Set-Variable -Scope Script -Name m365PortalConnection -Value $null
            $script:m365CacheStore = @{}
        }

        It 'isolates a scoped <Method> through bootstrap, transport and subsequent active self-heal' -TestCases @(
            @{ Method = 'Get' }
            @{ Method = 'Post' }
        ) {
            param($Method)
            $active = & $script:newTestPortalWebSession
            $original = Set-M365PortalConnectionSettings -WebSession $active -AuthSource PortalCookies -AuthFlow BrowserSignIn -RetainedProfilePath 'active-profile' -SkipValidation
            $generation = $script:m365PortalConnectionGeneration
            $activeHeaders = $script:m365PortalHeaders
            $null = Set-M365Cache -CacheKey 'CurrentUser' -Value 'active-user'
            $alternate = & $script:newTestPortalWebSession -WithoutAjaxSessionKey -TenantId '22222222-2222-2222-2222-222222222222'
            $alternate.Cookies.Add([Net.Cookie]::new('x-portal-routekey', 'alternate-route', '/', 'admin.cloud.microsoft'))
            $alternate.MaximumRetryCount = 3

            Mock Invoke-M365PortalPostLandingBootstrap {
                $key = if ([object]::ReferenceEquals($WebSession, $script:m365PortalSession)) { 'renewed' } else { 'alternate' }
                $WebSession.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', $key, '/', 'admin.cloud.microsoft'))
            }
            Mock Invoke-RestMethod {
                if ($Method -eq 'Post') { throw 'Synthetic failure' }
                if ($Uri -like '*/start') {
                    $response = [Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::Found)
                    $response.Headers.Location = [uri]'/next'
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Redirect', $response)
                }
                'done'
            }
            $request = @{ Path = '/start'; Method = $Method; WebSession = $alternate; Headers = @{ Accept = 'application/json' } }
            if ($Method -eq 'Post') {
                { Invoke-M365AdminRestMethod @request } | Should -Throw '*unconfirmed*'
                $attempts = 1
            }
            else {
                Invoke-M365AdminRestMethod @request | Should -BeExactly 'done'
                $attempts = 2
            }
            Should -Invoke Invoke-RestMethod -Times $attempts -Exactly -ParameterFilter {
                [object]::ReferenceEquals($WebSession, $alternate) -and $Headers.AjaxSessionKey -eq 'alternate' -and
                $Headers['x-portal-routekey'] -eq 'alternate-route' -and $Headers.Accept -eq 'application/json'
            }
            $alternate.MaximumRetryCount | Should -Be 3
            [object]::ReferenceEquals($script:m365PortalSession, $active) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalHeaders, $activeHeaders) | Should -BeTrue
            $script:m365PortalHeaders.AjaxSessionKey | Should -BeExactly 'ajax-session'
            $script:m365PortalConnectionGeneration | Should -Be $generation
            (Get-M365Cache -CacheKey 'CurrentUser').Value | Should -BeExactly 'active-user'

            Mock Invoke-WebRequest {
                if ($Headers.AjaxSessionKey -eq 'ajax-session') { throw 'Unauthorized' }
                [pscustomobject]@{ StatusCode = 200; Content = $Headers.AjaxSessionKey; Headers = @{} }
            }
            Invoke-M365PortalRequest -Path '/read' | Should -BeExactly 'renewed'
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter { [object]::ReferenceEquals($WebSession, $active) }
            $script:m365PortalConnection.Source | Should -BeExactly 'PortalCookies'
            $script:m365PortalConnection.AuthFlow | Should -BeExactly 'BrowserSignIn'
            $script:m365PortalRetainedProfilePath | Should -BeExactly 'active-profile'
            $script:m365PortalConnectionGeneration | Should -Be $generation
            (Get-M365Cache -CacheKey 'CurrentUser').Value | Should -BeExactly 'active-user'
        }

        It 'leaves a disconnected module disconnected until explicit Connect' {
            $session = & $script:newTestPortalWebSession
            Mock Invoke-RestMethod { 'ok' }
            Invoke-M365AdminRestMethod -Path '/read' -WebSession $session | Should -BeExactly 'ok'
            $script:m365PortalSession | Should -BeNullOrEmpty
            $script:m365PortalConnection | Should -BeNullOrEmpty
            (Connect-M365Portal -WebSession $session -SkipValidation).Source | Should -BeExactly 'WebSession'
            [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
        }

        It 'keeps the local policy across reconnects and applies it to bootstrap ShellInfo' {
            Mock Invoke-WebRequest {
                $content = if ($Uri -like '*/shellinfo') { '{"TID":"22222222-2222-2222-2222-222222222222"}' }
                else { '{}' }
                [pscustomobject]@{ StatusCode = 200; Content = $content; Headers = @{ 'Content-Type' = 'application/json' } }
            }
            try {
                Set-M365DataCachePolicy -Minutes 7
                $null = Connect-M365Portal -WebSession (& $script:newTestPortalWebSession -TenantId 'invalid')
                $entry = Get-M365Cache -CacheKey ShellInfo
                ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be 7
                Set-M365DataCachePolicy -Minutes 0
                Disconnect-M365Portal
                $null = Connect-M365Portal -WebSession (& $script:newTestPortalWebSession -TenantId 'invalid')
                $null = Get-M365AdminShellInfo -Raw
                $null = Get-M365AdminShellInfo -Raw
                Should -Invoke Invoke-WebRequest -Times 4 -Exactly -ParameterFilter { $Uri -like '*/shellinfo' }
                $script:m365CacheStore.Count | Should -Be 0
            }
            finally { Set-M365DataCachePolicy -Reset }
        }

        It 'falls back to ShellInfo for invalid tenant evidence and caches the same object shape as a fresh read' {
            $session = & $script:newTestPortalWebSession -TenantId 'invalid'
            Mock Invoke-WebRequest {
                $content = if ($Uri -like '*/shellinfo') {
                    '{"TID":"22222222-2222-2222-2222-222222222222","shellInfo":{"name":"test"}}'
                }
                else { '{"TID":"00000000-0000-0000-0000-000000000000"}' }
                [pscustomobject]@{ StatusCode = 200; Content = $content; Headers = @{ 'Content-Type' = 'application/json' } }
            }

            (Connect-M365Portal -WebSession $session).TenantId | Should -BeExactly '22222222-2222-2222-2222-222222222222'
            (Get-M365AdminShellInfo -Raw).shellInfo.name | Should -BeExactly 'test'
            $cached = Get-M365AdminShellInfo -RawJson
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/shellinfo' }
            Get-M365AdminShellInfo -Force -RawJson | Should -BeExactly $cached
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter { $Uri -like '*/shellinfo' }
        }

        It 'skips bootstrap caching for JSON served as text/plain and preserves text on cached and forced reads' {
            $session = & $script:newTestPortalWebSession
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Content = '{"shellInfo":{"name":"test"}}'
                    Headers = @{ 'Content-Type' = 'text/plain; charset=utf-8' }
                }
            }

            $null = Connect-M365Portal -WebSession $session
            Get-M365Cache -CacheKey 'ShellInfo' | Should -BeNullOrEmpty
            $fresh = Get-M365AdminShellInfo -Raw
            $fresh | Should -BeExactly '{"shellInfo":{"name":"test"}}'
            Get-M365AdminShellInfo -Raw | Should -BeExactly $fresh
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter { $Uri -like '*/shellinfo' }
            Get-M365AdminShellInfo -Force -Raw | Should -BeExactly $fresh
            Should -Invoke Invoke-WebRequest -Times 3 -Exactly -ParameterFilter { $Uri -like '*/shellinfo' }
        }

        It 'returns a successful connection with safe optional probe failure details' {
            $session = & $script:newTestPortalWebSession

            Mock Invoke-M365PortalRequest {
                if ($Path -in @('/admin/api/coordinatedbootstrap/shellinfo','/admin/api/navigation')) {
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
                }

                [pscustomobject]@{
                    StatusCode = 200
                    Content = '{}'
                    Headers = @{ 'Content-Type' = 'application/json' }
                }
            }

            $result = Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'UnitTest' -UserAgent 'UnitTestAgent/1.0'

            $result.Validated | Should -BeTrue
            $result.Validation.Count | Should -Be 4
            @($result.Validation | Where-Object StatusCode -EQ 200).Count | Should -Be 2
            foreach ($name in 'ShellInfo','Navigation') {
                ($result.Validation | Where-Object Name -EQ $name).Error | Should -Be 'HTTP 403 (Forbidden).'
            }
        }

        It 'retries the bootstrap flow when ClassicModernAdminDataStream returns the admin HTML shell' {
            $session = & $script:newTestPortalWebSession

            Mock Invoke-M365PortalPostLandingBootstrap {
                $state = [pscustomobject]@{
                    AjaxSessionKeyPresent = $true
                    LogClientAttempted = $true
                    LogClientSucceeded = $true
                    LogClientError = $null
                }
                $WebSession | Add-Member -NotePropertyName M365PortalBootstrapState -NotePropertyValue $state -Force

                return $WebSession
            }

            Mock Invoke-M365PortalRequest {
                switch ($Path) {
                    '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' {
                        $script:classicModernProbeCount++

                        if ($script:classicModernProbeCount -eq 1) {
                            return [pscustomobject]@{
                                StatusCode = 200
                                Content = '<html><body>Temporary portal shell</body></html>'
                                Headers = @{ 'Content-Type' = 'text/html' }
                            }
                        }

                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '$Config = {"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'text/html' }
                        }
                    }
                    '/admin/api/coordinatedbootstrap/shellinfo' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    '/admin/api/navigation' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    '/admin/api/features/all' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    default {
                        throw "Unexpected path: $Path"
                    }
                }
            }

            $result = Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'UnitTest' -UserAgent 'UnitTestAgent/1.0'

            $result.TenantId | Should -Be '11111111-1111-1111-1111-111111111111'
            $result.Username | Should -Be 'admin@contoso.com'
            $script:classicModernProbeCount | Should -Be 2

            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 1
            Should -Invoke Invoke-M365PortalRequest -Times 5 -ParameterFilter {
                $SkipConnectionRefresh -and $SkipAutoHeal
            }
        }

        It 'surfaces logclient failures when the HTML shell persists after the retry' {
            $session = & $script:newTestPortalWebSession

            Mock Invoke-M365PortalPostLandingBootstrap {
                $state = [pscustomobject]@{
                    AjaxSessionKeyPresent = $true
                    LogClientAttempted = $true
                    LogClientSucceeded = $false
                    LogClientError = 'logclient failed with 500'
                }
                $WebSession | Add-Member -NotePropertyName M365PortalBootstrapState -NotePropertyValue $state -Force

                return $WebSession
            }

            Mock Invoke-M365PortalRequest {
                return [pscustomobject]@{
                    StatusCode = 200
                    Content = '<html><body>Portal shell</body></html>'
                    Headers = @{ 'Content-Type' = 'text/html' }
                }
            } -ParameterFilter {
                $Path -eq '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'
            }

            {
                Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'UnitTest' -UserAgent 'UnitTestAgent/1.0'
            } | Should -Throw '*ClassicModernAdminDataStream*HTML error shell*logclient failed with 500*'

            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 1
        }

        It 'keeps the active session and routing visible while rejecting a candidate' {
            $active = & $script:newTestPortalWebSession
            $original = Set-M365PortalConnectionSettings -WebSession $active -SkipValidation
            $script:fixtureActiveSession = $active
            $script:fixtureActiveConnection = $original
            $script:fixtureActiveHeaders = $script:m365PortalHeaders
            $script:m365CacheStore['sentinel'] = 'active-cache'
            $candidate = & $script:newTestPortalWebSession
            $candidate.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', 'candidate-ajax', '/', 'admin.cloud.microsoft'))
            $script:fixtureCandidate = $candidate
            $script:fixtureProbeSawActive = $false
            $script:fixtureProbeUsedCandidate = $false
            Mock Invoke-M365PortalRequest {
                $script:fixtureProbeSawActive = [object]::ReferenceEquals($script:m365PortalSession, $script:fixtureActiveSession) -and
                    [object]::ReferenceEquals($script:m365PortalConnection, $script:fixtureActiveConnection) -and
                    [object]::ReferenceEquals($script:m365PortalHeaders, $script:fixtureActiveHeaders)
                $script:fixtureProbeUsedCandidate = [object]::ReferenceEquals($WebSession, $script:fixtureCandidate) -and
                    $ValidationHeaders['AjaxSessionKey'] -eq 'candidate-ajax'
                throw 'Synthetic candidate validation failure.'
            }

            { Set-M365PortalConnectionSettings -WebSession $candidate } | Should -Throw '*candidate validation failure*'
            $script:fixtureProbeSawActive | Should -BeTrue
            $script:fixtureProbeUsedCandidate | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalSession, $active) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalHeaders, $script:fixtureActiveHeaders) | Should -BeTrue
            $script:m365PortalHeaders['AjaxSessionKey'] | Should -BeExactly 'ajax-session'
            $script:m365CacheStore['sentinel'] | Should -BeExactly 'active-cache'
        }

        It 'clears tenant data and access tokens only after an independent session succeeds' {
            $active = & $script:newTestPortalWebSession
            $old = Set-M365PortalConnectionSettings -WebSession $active -SkipValidation
            $userKey = 'M365AdminUserSetting:CurrentUser'
            $tokenKey = 'M365AdminAccessToken:GraphAT:main'
            foreach ($key in @($userKey, $tokenKey)) {
                $script:m365CacheStore["$($old.TenantId)::$key"] = [pscustomobject]@{
                    Value = 'old-account-data'
                    NotValidAfter = (Get-Date).ToUniversalTime().AddMinutes(5)
                }
            }

            $null = Set-M365PortalConnectionSettings -WebSession $active -SkipValidation
            (Get-M365Cache -CacheKey $userKey).Value | Should -BeExactly 'old-account-data'
            (Get-M365Cache -CacheKey $tokenKey).Value | Should -BeExactly 'old-account-data'

            $candidate = & $script:newTestPortalWebSession
            $candidate.Cookies.Add([Net.Cookie]::new('s.userid', 'other%40contoso.com', '/', 'admin.cloud.microsoft'))
            $new = Set-M365PortalConnectionSettings -WebSession $candidate -SkipValidation
            $new.TenantId | Should -BeExactly $old.TenantId
            $new.Username | Should -BeExactly 'other@contoso.com'
            Get-M365Cache -CacheKey $userKey | Should -BeNullOrEmpty
            Get-M365Cache -CacheKey $tokenKey | Should -BeNullOrEmpty
        }

        It 'rejects a session sharing the active cookie container before validation' {
            $active = & $script:newTestPortalWebSession
            $original = Set-M365PortalConnectionSettings -WebSession $active -SkipValidation
            $candidate = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $candidate.Cookies = $active.Cookies
            Mock Invoke-M365PortalRequest { throw 'Unexpected candidate request.' }

            { Set-M365PortalConnectionSettings -WebSession $candidate } | Should -Throw '*shares state with the active*'
            [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }

        It 'bootstraps a missing AjaxSessionKey on a supplied session via <Route>' -ForEach @(
            @{ Route = 'connection settings' }
            @{ Route = 'public WebSession' }
        ) {
            $session = & $script:newTestPortalWebSession -WithoutAjaxSessionKey

            Mock Invoke-M365PortalPostLandingBootstrap {
                $WebSession.Cookies.Add([System.Net.Cookie]::new('s.AjaxSessionKey', 'ajax-session', '/', 'admin.cloud.microsoft'))
                $state = [pscustomobject]@{
                    AjaxSessionKeyPresent = $true
                    LogClientAttempted = $true
                    LogClientSucceeded = $true
                    LogClientError = $null
                }
                $WebSession | Add-Member -NotePropertyName M365PortalBootstrapState -NotePropertyValue $state -Force

                return $WebSession
            }

            Mock Invoke-M365PortalRequest {
                switch ($Path) {
                    '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '$Config = {"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'text/html' }
                        }
                    }
                    '/admin/api/coordinatedbootstrap/shellinfo' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    '/admin/api/navigation' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    '/admin/api/features/all' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    default {
                        throw "Unexpected path: $Path"
                    }
                }
            }

            $result = if ($Route -eq 'public WebSession') {
                Connect-M365Portal -WebSession $session -UserAgent 'UnitTestAgent/1.0'
            } else {
                Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'UnitTest' -UserAgent 'UnitTestAgent/1.0'
            }

            $result.TenantId | Should -Be '11111111-1111-1111-1111-111111111111'
            $script:m365PortalHeaders['AjaxSessionKey'] | Should -Be 'ajax-session'

            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 1
        }

        It 'projects token freshness metadata onto the stored connection' {
            $session = & $script:newTestPortalWebSession
            $tokenMetadata = [pscustomobject]@{
                Source         = 'id_token'
                ExpiresOnUtc   = [datetime]::UtcNow.AddMinutes(55)
                FreshUntilUtc  = [datetime]::UtcNow.AddMinutes(50)
                IssuedAtUtc    = [datetime]::UtcNow.AddMinutes(-5)
                Audience       = 'https://admin.cloud.microsoft/'
            }
            $session | Add-Member -NotePropertyName M365TokenMetadata -NotePropertyValue $tokenMetadata -Force

            Mock Invoke-M365PortalPostLandingBootstrap { $WebSession }

            Mock Invoke-M365PortalRequest {
                switch ($Path) {
                    '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '$Config = {"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'text/html' }
                        }
                    }
                    '/admin/api/coordinatedbootstrap/shellinfo' {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{"TID":"11111111-1111-1111-1111-111111111111"}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                    default {
                        return [pscustomobject]@{
                            StatusCode = 200
                            Content = '{}'
                            Headers = @{ 'Content-Type' = 'application/json' }
                        }
                    }
                }
            }

            $result = Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'UnitTest' -AuthFlow 'Credential' -UserAgent 'UnitTestAgent/1.0'

            $result.TokenMetadata.Source | Should -Be 'id_token'
            $result.TokenFreshnessSource | Should -Be 'id_token'
            $result.TokenExpiresOnUtc | Should -Be $tokenMetadata.ExpiresOnUtc
            $result.TokenFreshUntilUtc | Should -Be $tokenMetadata.FreshUntilUtc
            $result.TokenIssuedAtUtc | Should -Be $tokenMetadata.IssuedAtUtc
            $result.TokenAudience | Should -Be 'https://admin.cloud.microsoft/'
            $result.TokenFresh | Should -BeTrue
            $result.TokenRefreshRecommended | Should -BeFalse
            $result.RefreshedAt | Should -Not -BeNullOrEmpty
        }

        It 'does not carry prior connection age or token metadata into a new session' {
            $previousSession = & $script:newTestPortalWebSession -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            $previousConnectedAt = (Get-Date).AddHours(-6)
            $previousTokenMetadata = [pscustomobject]@{
                Source         = 'old_id_token'
                ExpiresOnUtc   = [datetime]::UtcNow.AddMinutes(10)
                FreshUntilUtc  = [datetime]::UtcNow.AddMinutes(5)
                IssuedAtUtc    = [datetime]::UtcNow.AddMinutes(-50)
                Audience       = 'https://admin.cloud.microsoft/'
            }

            Set-Variable -Scope Script -Name m365PortalSession -Value $previousSession
            Set-Variable -Scope Script -Name m365PortalConnection -Value ([pscustomobject]@{
                ConnectedAt                   = $previousConnectedAt
                TenantId                      = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
                AuthFlow                      = 'OldFlow'
                TokenMetadata                 = $previousTokenMetadata
                TokenRefreshSatisfiedUntilUtc = $previousTokenMetadata.FreshUntilUtc
            })
            Set-Variable -Scope Script -Name m365PortalHeaders -Value @{}

            $newSession = & $script:newTestPortalWebSession -TenantId '22222222-2222-2222-2222-222222222222'
            $result = Set-M365PortalConnectionSettings -WebSession $newSession -AuthSource 'NewFlow' -UserAgent 'UnitTestAgent/1.0' -SkipValidation

            $result.TenantId | Should -Be '22222222-2222-2222-2222-222222222222'
            $result.AuthFlow | Should -Be 'NewFlow'
            $result.TokenMetadata | Should -BeNullOrEmpty
            $result.TokenFreshnessSource | Should -BeNullOrEmpty
            $result.TokenRefreshSatisfiedUntilUtc | Should -BeNullOrEmpty
            $result.ConnectedAt | Should -Not -Be $previousConnectedAt
            ($result.ConnectedAt -gt $previousConnectedAt) | Should -BeTrue
        }

        It 'preserves prior connection age and token metadata when refreshing the same session' {
            $session = & $script:newTestPortalWebSession
            $previousConnectedAt = (Get-Date).AddHours(-3)
            $previousTokenMetadata = [pscustomobject]@{
                Source         = 'id_token'
                ExpiresOnUtc   = [datetime]::UtcNow.AddMinutes(20)
                FreshUntilUtc  = [datetime]::UtcNow.AddMinutes(15)
                IssuedAtUtc    = [datetime]::UtcNow.AddMinutes(-40)
                Audience       = 'https://admin.cloud.microsoft/'
            }

            Set-Variable -Scope Script -Name m365PortalSession -Value $session
            Set-Variable -Scope Script -Name m365PortalConnection -Value ([pscustomobject]@{
                ConnectedAt                   = $previousConnectedAt
                TenantId                      = '11111111-1111-1111-1111-111111111111'
                AuthFlow                      = 'Credential'
                TokenMetadata                 = $previousTokenMetadata
                TokenRefreshSatisfiedUntilUtc = $previousTokenMetadata.FreshUntilUtc
            })
            Set-Variable -Scope Script -Name m365PortalHeaders -Value @{}

            $result = Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'Credential' -UserAgent 'UnitTestAgent/1.0' -SkipValidation

            $result.ConnectedAt | Should -Be $previousConnectedAt
            $result.TokenMetadata.Source | Should -Be 'id_token'
            $result.TokenRefreshSatisfiedUntilUtc | Should -Be $previousTokenMetadata.FreshUntilUtc
        }
    }

    Describe 'Invoke-M365PortalRequest' {
        BeforeEach {
            $script:staleTokenFreshUntilUtc = [datetime]::UtcNow.AddMinutes(-6)
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{
                AjaxSessionKey    = 'ajax-session'
                'x-portal-routekey' = 'route-key'
            }
            $script:m365PortalConnection = [pscustomobject]@{
                TokenMetadata                 = [pscustomobject]@{
                    Source        = 'AdminPortalIdToken'
                    ExpiresOnUtc  = [datetime]::UtcNow.AddMinutes(-1)
                    FreshUntilUtc = $script:staleTokenFreshUntilUtc
                    IssuedAtUtc   = [datetime]::UtcNow.AddMinutes(-66)
                    Audience      = 'https://admin.cloud.microsoft/'
                }
                TokenFreshUntilUtc           = $script:staleTokenFreshUntilUtc
                TokenRefreshSatisfiedUntilUtc = $null
                TokenRefreshRecommended      = $true
            }

            Mock Update-M365PortalConnectionSettings { }
            Mock Invoke-M365PortalPostLandingBootstrap { }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Content    = '{}'
                    Headers    = @{ 'Content-Type' = 'application/json' }
                }
            }
        }

        AfterEach {
            Set-Variable -Scope Script -Name m365PortalSession -Value $null
            Set-Variable -Scope Script -Name m365PortalHeaders -Value $null
            Set-Variable -Scope Script -Name m365PortalConnection -Value $null
        }

        It 'uses only candidate routing headers for a validation request' {
            $candidate = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:fixtureWireCandidate = $candidate
            $validationHeaders = @{ Accept = 'application/json'; AjaxSessionKey = 'candidate-ajax' }

            $null = Invoke-M365PortalRequest -Path '/admin/api/navigation' -WebSession $candidate -ValidationHeaders $validationHeaders -SkipConnectionRefresh -SkipAutoHeal

            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
                [object]::ReferenceEquals($WebSession, $script:fixtureWireCandidate) -and
                    $Headers['AjaxSessionKey'] -eq 'candidate-ajax' -and
                    -not $Headers.ContainsKey('x-portal-routekey')
            }
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            $script:m365PortalHeaders['AjaxSessionKey'] | Should -BeExactly 'ajax-session'
            $script:m365PortalHeaders['x-portal-routekey'] | Should -BeExactly 'route-key'
        }

        It 'marks a stale token freshness window as satisfied after a successful proactive self-heal' {
            $null = Invoke-M365PortalRequest -Path '/admin/api/navigation'

            $script:m365PortalSession.M365TokenRefreshSatisfiedUntilUtc | Should -Be $script:staleTokenFreshUntilUtc
            $script:m365PortalConnection.TokenRefreshSatisfiedUntilUtc | Should -Be $script:staleTokenFreshUntilUtc
            $script:m365PortalConnection.TokenRefreshRecommended | Should -BeFalse

            $script:m365PortalSession | Add-Member -NotePropertyName M365LastTokenRefreshAttemptAt -NotePropertyValue (Get-Date).AddMinutes(-6) -Force

            $null = Invoke-M365PortalRequest -Path '/admin/api/navigation'

            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 1
        }
    }

    Describe 'Test-M365PortalConnectionNeedsRefresh' {
        It 'treats a missing header map as needing refresh' {
            $connection = [pscustomobject]@{
                TokenRefreshRecommended = $false
            }

            (Test-M365PortalConnectionNeedsRefresh -Connection $connection) | Should -BeTrue
        }
    }
}
