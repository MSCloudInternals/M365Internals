InModuleScope M365Internals {
    Describe 'Get-M365PortalConnectionStatus' {
        BeforeEach {
            $script:m365PortalSession = $null
            $script:m365PortalConnection = $null
            $script:m365PortalRetainedProfilePath = $null
            $profile = (New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString()))).FullName
            Mock Clear-M365Cache {}
            Mock Invoke-WebRequest { throw 'Unexpected network request' }
            Mock Invoke-RestMethod { throw 'Unexpected network request' }
            Mock Invoke-M365BrowserAuthentication { throw 'Unexpected authentication' }

            $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            foreach ($pair in @(
                @('RootAuthToken', 'root'), @('SPAAuthCookie', 'spa'), @('OIDCAuthCookie', 'oidc'),
                @('s.AjaxSessionKey', 'ajax'), @('s.UserTenantId', '11111111-1111-1111-1111-111111111111'),
                @('x-portal-routekey', 'route'), @('UserLoginRef', '%2Fhomepage')
            )) {
                $session.Cookies.Add([System.Net.Cookie]::new($pair[0], $pair[1], '/', 'admin.cloud.microsoft'))
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365PortalConnection = $null
            $script:m365PortalRetainedProfilePath = $null
        }

        It 'rejects a reset without a connection before authentication or validation' {
            { Connect-M365Portal -ResetWebSession } | Should -Throw '*No active*'
            Should -Invoke Invoke-WebRequest -Exactly -Times 0
            Should -Invoke Invoke-M365BrowserAuthentication -Exactly -Times 0
        }

        It 'reports the shell principal for opaque accounts only with <Evidence>' -ForEach @(
            @{ Evidence = 'a matching tenant'; Expected = 'admin@example.test' }
            @{ Evidence = 'a different tenant'; Expected = 'opaque-id' }
            @{ Evidence = 'no shell identity'; Expected = 'opaque-id' }
            @{ Evidence = 'an array principal'; Expected = 'opaque-id' }
            @{ Evidence = 'a malformed principal'; Expected = 'opaque-id' }
            @{ Evidence = 'no validation'; Expected = 'opaque-id' }
        ) {
            $session.Cookies.Add([Net.Cookie]::new('s.userid', 'opaque-id', '/', 'admin.cloud.microsoft'))
            $client = @{ TID = '11111111-1111-1111-1111-111111111111'; UPN = 'admin@example.test' }
            if ($Evidence -eq 'a different tenant') { $client.TID = '22222222-2222-2222-2222-222222222222' }
            if ($Evidence -eq 'an array principal') { $client.UPN = @($client.UPN) }
            if ($Evidence -eq 'a malformed principal') { $client.UPN = 'bad @example.test' }
            $navigation = @{ ClientData = ($client | ConvertTo-Json -Compress) } | ConvertTo-Json -Compress
            $content = @{ shellInfo = @{ navBarJson = $navigation } } | ConvertTo-Json -Compress
            if ($Evidence -eq 'no shell identity') { $content = '{}' }
            Mock Invoke-M365PortalRequest {
                @{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = if ($Path -like '*/shellinfo') { $content } else { '{}' }
                }
            }
            $result = Connect-M365Portal -WebSession $session -SkipValidation:($Evidence -eq 'no validation')
            $result.Username | Should -BeExactly $Expected
            $result.UserId | Should -BeExactly $Expected
            if ($Evidence -eq 'a matching tenant') {
                $reset = Connect-M365Portal -ResetWebSession
                $reset.Username | Should -BeExactly $Expected
                Update-M365PortalConnectionSettings
                $script:m365PortalConnection.UserId | Should -BeExactly $Expected
                $script:m365PortalSession.Cookies.Add([Net.Cookie]::new('s.userid', 'different', '/', 'admin.cloud.microsoft'))
                { Connect-M365Portal -ResetWebSession } | Should -Throw '*account changed*'
                Disconnect-M365Portal
                $script:m365PortalAccountHint | Should -BeNullOrEmpty
            }
        }

        It 'validates an independent reset candidate with <Evidence> tenant evidence' -ForEach @(
            @{ Evidence = 'matching'; Tenant = '11111111-1111-1111-1111-111111111111' }
            @{ Evidence = 'conflicting'; Tenant = '22222222-2222-2222-2222-222222222222' }
            @{ Evidence = 'missing'; Tenant = $null }
            @{ Evidence = 'account drift'; Tenant = '11111111-1111-1111-1111-111111111111'; Upn = 'other@example.test' }
        ) {
            $session.Cookies.Add([Net.Cookie]::new('s.userid', 'admin@example.test', '/', 'admin.cloud.microsoft'))
            $original = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -UserAgent 'fixture-agent' -SkipValidation
            $generation = $script:m365PortalConnectionGeneration
            $headers = $script:m365PortalHeaders
            $clientData = @{ TID = $Tenant; UPN = $Upn } | ConvertTo-Json -Compress
            $navigation = @{ ClientData = $clientData } | ConvertTo-Json -Compress
            $content = @{ shellInfo = @{ navBarJson = $navigation } } | ConvertTo-Json -Compress
            Mock Set-M365Cache {}
            Mock Invoke-M365PortalRequest {
                $WebSession.Headers['fixture'] = 'candidate'
                $WebSession.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', 'new-ajax', '/', 'admin.cloud.microsoft'))
                @{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = if ($Path -like '*/shellinfo') { $content } else { '{}' }
                }
            }
            if ($Evidence -eq 'matching') {
                $result = Connect-M365Portal -ResetWebSession
                $result.Validated | Should -BeTrue
                $result.AuthFlow | Should -Be BrowserSignIn
                $result.TenantId | Should -Be $original.TenantId
                $script:m365PortalSession.UserAgent | Should -Be 'fixture-agent'
                $script:m365PortalSession.Headers['fixture'] | Should -Be 'candidate'
                $script:m365PortalHeaders.AjaxSessionKey | Should -Be 'new-ajax'
                $script:m365PortalConnectionGeneration | Should -Not -Be $generation
                Should -Invoke Clear-M365Cache -Exactly -Times 2
            }
            else {
                $failure = if ($Evidence -eq 'account drift') { '*account changed*' } else { '*verify the active tenant*' }
                { Connect-M365Portal -ResetWebSession } | Should -Throw $failure
                [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalHeaders, $headers) | Should -BeTrue
                $script:m365PortalConnectionGeneration | Should -Be $generation
                Should -Invoke Clear-M365Cache -Exactly -Times 1
                Should -Invoke Set-M365Cache -Exactly -Times 0
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 4 -ParameterFilter {
                $SkipConnectionRefresh -and $SkipAutoHeal -and $ValidationHeaders -and
                -not [object]::ReferenceEquals($WebSession, $session)
            }
            $session.Headers.ContainsKey('fixture') | Should -BeFalse
            $session.Cookies.GetCookies('https://admin.cloud.microsoft/')['s.AjaxSessionKey'].Value | Should -Be 'ajax'
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
        }

        It 'requires fresh shell evidence on passkey reset with <Scenario>' -ForEach @(
            @{ Scenario = 'an unrelated stream TID'; Unrelated = $true; Succeeds = $true }
            @{ Scenario = 'no tenant cookie and an unrelated stream TID'; NoCookie = $true; Unrelated = $true; Succeeds = $true }
            @{ Scenario = 'a non-GUID final cookie'; FinalCookie = 'opaque-metadata'; Succeeds = $true }
            @{ Scenario = 'the empty GUID as final cookie'; FinalCookie = '00000000-0000-0000-0000-000000000000'; Succeeds = $true }
            @{ Scenario = 'a conflicting final cookie'; FinalCookie = '22222222-2222-2222-2222-222222222222' }
            @{ Scenario = 'a non-GUID cookie and missing shell evidence'; FinalCookie = 'opaque-metadata'; MissingShell = $true }
            @{ Scenario = 'an array instead of a shell tenant'; ArrayTenant = $true }
            @{ Scenario = 'missing shell evidence despite a matching stream TID'; MissingShell = $true }
        ) {
            $tenant = '11111111-1111-1111-1111-111111111111'
            $other = '22222222-2222-2222-2222-222222222222'
            $principal = '33333333-3333-3333-3333-333333333333'
            $session.Cookies.Add([Net.Cookie]::new('s.userid', 'admin%40example.test', '/', 'admin.cloud.microsoft'))
            Mock Invoke-M365PasskeyAuthentication { $session }
            Mock Invoke-M365PortalPostLandingBootstrap {}
            Mock Set-M365Cache {}
            $original = Connect-M365Portal -Passkey -KeyFilePath fixture -SkipValidation
            if ($NoCookie) {
                $session.Cookies.GetCookies('https://admin.cloud.microsoft/')['s.UserTenantId'].Expired = $true
            }
            Mock Invoke-WebRequest {
                $candidate = -not [object]::ReferenceEquals($WebSession, $session)
                $body = switch -Wildcard ($Uri) {
                    '*/ClassicModernAdminDataStream*' {
                        $hint = if ($Unrelated) { $other } else { $tenant }
                        '{"related":{"TID":"' + $hint + '"}}'
                    }
                    '*/shellinfo' {
                        $client = @{ TID = $tenant; UID = $principal; UPN = 'admin@example.test' }
                        if ($candidate -and $ArrayTenant) { $client.TID = @($tenant) }
                        if ($candidate -and $MissingShell) { $client.Remove('TID') }
                        $nav = @{ ClientData = ($client | ConvertTo-Json -Compress) } | ConvertTo-Json -Compress
                        @{ shellInfo = @{ navBarJson = $nav } } | ConvertTo-Json -Compress
                    }
                    '*/currentUser' {
                        @{ UserInfo = @{ ObjectId = $principal; UserPrincipalName = 'admin@example.test' } } | ConvertTo-Json -Compress
                    }
                    default { '{}' }
                }
                if ($candidate -and $FinalCookie -and $Uri -like '*/features/all') {
                    $WebSession.Cookies.Add([Net.Cookie]::new('s.UserTenantId', $FinalCookie, '/', 'admin.cloud.microsoft'))
                }
                [pscustomobject]@{ StatusCode = 200; Headers = @{ 'Content-Type' = @('application/json; charset=utf-8') }; Content = $body }
            }

            $before = Test-M365PortalIdentity -ExpectedPrincipalId $principal -ExpectedTenantId $tenant
            $before.AccountVerification | Should -Be Verified
            $before.ResourceTenantVerification | Should -Be Verified
            if ($Succeeds) {
                $reset = Connect-M365Portal -ResetWebSession
                $reset.TenantId | Should -Be $tenant
                $reset.AuthFlow | Should -Be SoftwarePasskey
                $reset.Validated | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeFalse
                Update-M365PortalConnectionSettings
                $script:m365PortalConnection.TenantId | Should -Be $tenant
            }
            else {
                { Connect-M365Portal -ResetWebSession } | Should -Throw '*verify the active tenant*'
                [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
                Should -Invoke Set-M365Cache -Exactly -Times 0
            }
            $identity = Test-M365PortalIdentity -ExpectedPrincipalId $principal -ExpectedTenantId $tenant
            $identity.AccountVerification | Should -Be Verified
            $identity.ResourceTenantVerification | Should -Be Verified
        }

        It 'rejects reset when <Cookie> <Change> during <Probe>' -ForEach @(
            @{ Cookie = 'RootAuthToken'; Change = 'expires'; Probe = '/admin/api/features/all' }
            @{ Cookie = 'SPAAuthCookie'; Change = 'rotates'; Probe = '/admin/api/navigation' }
            @{ Cookie = 'OIDCAuthCookie'; Change = 'rotates'; Probe = '/admin/api/coordinatedbootstrap/shellinfo' }
            @{ Cookie = 'RootAuthToken'; Change = 'is shadowed'; Probe = '/admin/api/features/all' }
        ) {
            $original = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            $generation = $script:m365PortalConnectionGeneration
            $headers = $script:m365PortalHeaders
            $client = @{ TID = $original.TenantId } | ConvertTo-Json -Compress
            $nav = @{ ClientData = $client } | ConvertTo-Json -Compress
            $shellJson = @{ shellInfo = @{ navBarJson = $nav } } | ConvertTo-Json -Compress
            Mock Set-M365Cache {}
            Mock Invoke-M365PortalRequest {
                if ($Path -eq $Probe) {
                    $item = $WebSession.Cookies.GetCookies('https://admin.cloud.microsoft/')[$Cookie]
                    switch ($Change) {
                        'expires' { $item.Expired = $true }
                        'rotates' { $item.Value = $item.Value.ToUpperInvariant() }
                        'is shadowed' {
                            $WebSession.Cookies.Add([Net.Cookie]::new($Cookie, 'private-fixture', '/admin/api', 'admin.cloud.microsoft'))
                        }
                    }
                }
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $shellJson }
            }

            { Connect-M365Portal -ResetWebSession } | Should -Throw '*authentication cookies*'
            [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalHeaders, $headers) | Should -BeTrue
            $script:m365PortalConnectionGeneration | Should -Be $generation
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
            Should -Invoke Clear-M365Cache -Exactly -Times 1
            Should -Invoke Set-M365Cache -Times 0
        }

        It '<Flow> handles <Scenario> on an admin API path' -ForEach @(
            foreach ($flow in 'Reset', 'ExplicitTenant') {
                foreach ($case in @(
                    @{ Scenario = 'a conflicting tenant'; Name = 's.UserTenantId'; Value = '22222222-2222-2222-2222-222222222222' }
                    @{ Scenario = 'an empty-path tenant'; Name = 's.UserTenantId'; Value = '22222222-2222-2222-2222-222222222222'; Scope = '' }
                    @{ Scenario = 'a tenant scoped to CurrentUser'; Name = 's.UserTenantId'; Value = '22222222-2222-2222-2222-222222222222'; Scope = '/admin/api/users/currentUser' }
                    @{ Scenario = 'a conflicting parent domain tenant'; Name = 's.UserTenantId'; Value = '22222222-2222-2222-2222-222222222222'; Domain = '.cloud.microsoft' }
                    @{ Scenario = 'a rotated tenant'; Name = 's.UserTenantId'; Initial = '11111111-1111-1111-1111-111111111111'; Value = '22222222-2222-2222-2222-222222222222' }
                    @{ Scenario = 'a changed account'; Name = 's.userid'; Value = 'other%40example.test' }
                    @{ Scenario = 'a rotated account'; Name = 's.userid'; Initial = 'admin%40example.test'; Value = 'other%40example.test' }
                    @{ Scenario = 'an existing account conflicting with the shell'; Name = 's.userid'; Initial = 'other%40example.test'; Unchanged = $true }
                    @{ Scenario = 'a preexisting unrelated tenant on another API'; Name = 's.UserTenantId'; Initial = '22222222-2222-2222-2222-222222222222'; Scope = '/admin/api/settings/company'; Unchanged = $true }
                    @{ Scenario = 'a removed account'; Name = 's.userid'; Initial = 'admin%40example.test'; RemoveCookie = $true }
                    @{ Scenario = 'a removed auth cookie'; Name = 'SPAAuthCookie'; Initial = 'spa'; RemoveCookie = $true }
                    @{ Scenario = 'a rotated auth cookie'; Name = 'OIDCAuthCookie'; Initial = 'oidc'; Value = 'new-fixture' }
                    @{ Scenario = 'a preexisting auth conflict'; Name = 'RootAuthToken'; Initial = 'other-fixture'; Unchanged = $true }
                    @{ Scenario = 'an equivalent account'; Name = 's.userid'; Initial = 'admin%40example.test'; Value = 'ADMIN@example.test'; Accept = $true }
                    @{ Scenario = 'a matching tenant'; Name = 's.UserTenantId'; Value = '11111111-1111-1111-1111-111111111111'; Accept = $true }
                    @{ Scenario = 'opaque metadata'; Name = 's.UserTenantId'; Value = 'opaque'; Accept = $true }
                    @{ Scenario = 'opaque metadata without shell proof'; Name = 's.UserTenantId'; Value = 'opaque'; NoShell = $true }
                    @{ Scenario = 'another host tenant'; Name = 's.UserTenantId'; Value = '22222222-2222-2222-2222-222222222222'; Domain = 'other.cloud.microsoft'; Accept = $true }
                    @{ Scenario = 'another host auth cookie'; Name = 'RootAuthToken'; Value = 'other-fixture'; Domain = 'other.cloud.microsoft'; Accept = $true }
                )) {
                    $case + @{ Flow = $flow }
                }
            }
        ) {
            $cookiePath = if ($null -ne $Scope) { $Scope } else { '/admin/api' }
            $cookieDomain = if ($Domain) { $Domain } else { 'admin.cloud.microsoft' }
            $original = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            $generation = $script:m365PortalConnectionGeneration
            $headers = $script:m365PortalHeaders
            $candidate = Copy-M365PortalWebSession -WebSession $session
            $client = @{ UPN = 'admin@example.test' }
            if (-not $NoShell) { $client.TID = $original.TenantId }
            $nav = @{ ClientData = ($client | ConvertTo-Json -Compress) } | ConvertTo-Json -Compress
            $shellJson = @{ shellInfo = @{ navBarJson = $nav } } | ConvertTo-Json -Compress
            Mock Invoke-M365PasskeyAuthentication { $candidate }
            Mock Set-M365Cache {}
            Mock Invoke-M365PortalRequest {
                if ($Initial -and $Path -like '*/ClassicModernAdminDataStream*') {
                    $WebSession.Cookies.Add([Net.Cookie]::new($Name, $Initial, $cookiePath, $cookieDomain))
                }
                if ($Path -eq '/admin/api/features/all' -and -not $Unchanged) {
                    $update = [Net.Cookie]::new($Name, $Value, $cookiePath, $cookieDomain)
                    $update.Expired = [bool]$RemoveCookie
                    $WebSession.Cookies.Add($update)
                }
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $shellJson }
            }
            $options = if ($Flow -eq 'Reset') { @{ ResetWebSession = $true } }
                else { @{ Passkey = $true; KeyFilePath = 'fixture'; TenantId = $original.TenantId } }

            if ($Accept) {
                $result = Connect-M365Portal @options
                $result.Validated | Should -BeTrue
                $result.TenantId | Should -Be $original.TenantId
                $script:m365PortalConnectionGeneration | Should -Not -Be $generation
                Should -Invoke Set-M365Cache -Exactly -Times 1
            }
            else {
                $failure = if ($Flow -eq 'ExplicitTenant') { '*Software passkey authentication failed*' }
                    elseif ($Name -eq 's.UserTenantId') { '*verify the active tenant*' }
                    elseif ($Name -eq 's.userid') { '*account changed*' }
                    else { '*authentication cookies*' }
                { Connect-M365Portal @options } | Should -Throw $failure
                [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalHeaders, $headers) | Should -BeTrue
                $script:m365PortalConnectionGeneration | Should -Be $generation
                (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
                Should -Invoke Clear-M365Cache -Exactly -Times 1
                Should -Invoke Set-M365Cache -Times 0
            }
            if (-not $Unchanged) {
                Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter {
                    $Path -eq '/admin/api/features/all' -and -not [object]::ReferenceEquals($WebSession, $session)
                }
            }
        }

        It 'checks the requested tenant before publishing <Mode> with <Evidence>' -ForEach @(
            @{ Mode = 'SSO'; Evidence = 'wrong tenant'; WrongCookie = $true }
            @{ Mode = 'SSO'; Evidence = 'wrong tenant' }
            @{ Mode = 'SSO'; Evidence = 'missing tenant' }
            @{ Mode = 'SSO'; Evidence = 'wrong tenant'; Skip = $true }
            @{ Mode = 'SSO'; Evidence = 'matching tenant'; Success = $true }
            @{ Mode = 'SSO'; Evidence = 'matching tenant'; Skip = $true; Success = $true }
            @{ Mode = 'Browser'; Evidence = 'wrong tenant' }
            @{ Mode = 'Passkey'; Evidence = 'missing tenant' }
            @{ Mode = 'ESTS'; Evidence = 'wrong tenant' }
            @{ Mode = 'Phone'; Evidence = 'wrong tenant' }
            @{ Mode = 'TAP'; Evidence = 'wrong tenant' }
            @{ Mode = 'Credential'; Evidence = 'wrong tenant' }
            @{ Mode = 'Browser'; Evidence = 'missing tenant' }
            @{ Mode = 'Browser'; Evidence = 'matching tenant'; Success = $true }
        ) {
            $original = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            $generation = $script:m365PortalConnectionGeneration
            $headers = $script:m365PortalHeaders
            $expected = '22222222-2222-2222-2222-222222222222'
            $candidate = Copy-M365PortalWebSession -WebSession $session
            if (-not $WrongCookie) {
                $candidate.Cookies.Add([Net.Cookie]::new('s.UserTenantId', $expected, '/', 'admin.cloud.microsoft'))
            }
            $tenant = if ($Success) { $expected } elseif ($Evidence -eq 'wrong tenant') { $original.TenantId }
            $client = @{ TID = $tenant } | ConvertTo-Json -Compress
            $nav = @{ ClientData = $client } | ConvertTo-Json -Compress
            $shellJson = @{ shellInfo = @{ navBarJson = $nav } } | ConvertTo-Json -Compress
            Mock Set-M365Cache {}
            # Even a legacy helper result must not trigger a second sign-in on validation failure.
            $browserResult = @{ PortalWebSession = $candidate; EstsAuthCookieValue = 'fixture' }
            Mock Invoke-M365SsoAuthentication { $browserResult }
            Mock Invoke-M365BrowserAuthentication { $browserResult }
            Mock Invoke-M365PasskeyAuthentication { $candidate }
            Mock Invoke-M365PhoneSignInAuthentication { 'fixture' }
            Mock Invoke-M365TemporaryAccessPassAuthentication { 'fixture' }
            Mock Invoke-M365CredentialAuthentication { [pscustomobject]@{ WebSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new() } }
            Mock Get-M365BestEstsCookieValue { $null }
            Mock Invoke-WebRequest {}
            Mock Complete-M365AdminPortalSignIn { $candidate }
            Mock Invoke-M365PortalRequest {
                if ($Path -like '*/shellinfo') {
                    $content = if ([object]::ReferenceEquals($WebSession, $candidate)) { $shellJson } else { '{}' }
                }
                else {
                    $content = '{"TID":"22222222-2222-2222-2222-222222222222"}'
                }
                @{ StatusCode = 200; Headers = @{ 'Content-Type' = 'application/json' }; Content = $content }
            }
            $options = switch ($Mode) {
                'Browser' { @{ Browser = $true } }
                'Passkey' { @{ Passkey = $true; KeyFilePath = 'fixture' } }
                'ESTS' { @{ EstsAuthCookieValue = 'fixture' } }
                'Phone' { @{ PhoneSignIn = $true; Username = 'fixture@example.test' } }
                'TAP' { @{ TAP = [securestring]::new(); Username = 'fixture@example.test' } }
                'Credential' { @{ Credential = [pscredential]::new('fixture@example.test', [securestring]::new()) } }
                default { @{ SSO = $true } }
            }
            if ($Success) {
                $result = Connect-M365Portal @options -TenantId $expected -SkipValidation:$Skip
                $result.TenantId | Should -Be $expected
                $expectedFlow = if ($Mode -eq 'Browser') { 'BrowserSignIn' } else { 'SSO' }
                $result.AuthFlow | Should -Be $expectedFlow
                $result.Validated | Should -Be (-not $Skip)
                [object]::ReferenceEquals($script:m365PortalSession, $candidate) | Should -BeTrue
                $script:m365PortalConnectionGeneration | Should -Not -Be $generation
            }
            else {
                { Connect-M365Portal @options -TenantId $expected -SkipValidation:$Skip } | Should -Throw '*failed*'
                [object]::ReferenceEquals($script:m365PortalSession, $session) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
                [object]::ReferenceEquals($script:m365PortalHeaders, $headers) | Should -BeTrue
                $script:m365PortalConnectionGeneration | Should -Be $generation
                (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
                Should -Invoke Clear-M365Cache -Exactly -Times 1
                Should -Invoke Set-M365Cache -Times 0
            }
            if ($Mode -in 'Browser', 'SSO') {
                Should -Invoke Complete-M365AdminPortalSignIn -Times 0
                Should -Invoke Invoke-WebRequest -Times 0
            }
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter {
                $Path -like '*/shellinfo' -and [object]::ReferenceEquals($WebSession, $candidate) -and
                $SkipConnectionRefresh -and $SkipAutoHeal -and $ValidationHeaders
            }
        }

        It 'treats TenantId as metadata only with direct cookie input' {
            Mock Invoke-M365PortalPostLandingBootstrap {}
            Mock Invoke-M365PortalRequest { throw 'Unexpected validation probe' }
            $metadata = '11111111-1111-1111-1111-111111111111'
            $result = Connect-M365Portal -RootAuthToken root -SPAAuthCookie spa -OIDCAuthCookie oidc -AjaxSessionKey ajax -TenantId $metadata -SkipValidation
            $result.TenantId | Should -Be $metadata
            $result.AuthFlow | Should -Be PortalCookies
            $result.Validated | Should -BeFalse
            Should -Invoke Invoke-M365PortalRequest -Times 0
        }

        It 'rejects an invalid tenant constraint before sign-in' {
            { Connect-M365Portal -Browser -TenantId 'invalid' } | Should -Throw '*tenant GUID*'
            { Connect-M365Portal -Browser -TenantId ([guid]::Empty) } | Should -Throw '*tenant GUID*'
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0
        }

        It 'keeps the browser session after failed passkey validation and replaces it on success' {
            $original = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            Mock Invoke-M365PasskeyAuthentication { Copy-M365PortalWebSession -WebSession $session }
            Mock Invoke-M365PortalRequest { throw 'private-fixture' }
            { Connect-M365Portal -Passkey -KeyFilePath fixture } | Should -Throw '*Software passkey authentication failed*'
            [object]::ReferenceEquals($script:m365PortalConnection, $original) | Should -BeTrue
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue

            $result = Connect-M365Portal -Passkey -KeyFilePath fixture -SkipValidation
            $result.AuthFlow | Should -Be SoftwarePasskey
            $result.Source | Should -Be WebSession
            $result.PSObject.TypeNames | Should -Contain 'M365Portal.Connection'
            $result.PSObject.Properties.Name | Should -Not -Contain 'KeyFilePath'
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeFalse
        }

        It 'reports only local flags when disconnected' {
            $status = Get-M365PortalConnectionStatus
            $status.ConnectionPresent | Should -BeFalse
            $status.RetainedBrowserProfile | Should -BeFalse
            $status.PSTypeNames[0] | Should -BeExactly 'M365Portal.ConnectionStatus'
            $status.PSObject.Properties.Name | Should -BeExactly @('ConnectionPresent', 'RetainedBrowserProfile')
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0 -Exactly
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'reports a registered directory without disclosing the profile path' {
            $connection = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            $status = Get-M365PortalConnectionStatus
            $status.ConnectionPresent | Should -BeTrue
            $status.RetainedBrowserProfile | Should -BeTrue
            $status.PSTypeNames[0] | Should -BeExactly 'M365Portal.ConnectionStatus'
            $status.PSObject.Properties.Name | Should -BeExactly @('ConnectionPresent', 'RetainedBrowserProfile')
            $connection.PSObject.Properties.Name | Should -Not -Contain 'RetainedProfilePath'
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0 -Exactly
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'reports an unavailable directory after deletion or replacement with a file' {
            $null = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            Remove-Item -LiteralPath $profile
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeFalse
            $null = New-Item -ItemType File -Path $profile
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeFalse
        }

        It 'preserves retained status during an ordinary refresh' {
            $null = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            Update-M365PortalConnectionSettings
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
        }

        It 'clears retained status when a non-browser replacement uses the same input session' {
            $null = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            $null = Connect-M365Portal -WebSession $session -SkipValidation
            $status = Get-M365PortalConnectionStatus
            $status.ConnectionPresent | Should -BeTrue
            $status.RetainedBrowserProfile | Should -BeFalse
        }

        It 'preserves the established profile when browser authentication fails' {
            $null = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            Mock Invoke-M365BrowserAuthentication { throw 'Synthetic authentication failure' }
            { Connect-M365Portal -BrowserSignIn -SkipValidation } | Should -Throw '*Synthetic authentication failure*'
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
        }

        It 'records profile availability on the browser and SSO artifact routes' {
            Mock Invoke-M365BrowserAuthentication {
                [pscustomobject]@{ PortalWebSession = $session; RetainedProfilePath = $profile }
            }
            Mock Invoke-M365SsoAuthentication {
                [pscustomobject]@{ PortalWebSession = (Copy-M365PortalWebSession -WebSession $session); RetainedProfilePath = $profile }
            }
            $null = Connect-M365Portal -BrowserSignIn -SkipValidation
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
            $null = Connect-M365Portal -SSO -SkipValidation
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeTrue
        }

        It 'clears retained status when a private browser session replaces an existing connection' {
            $null = Set-M365PortalConnectionSettings -WebSession $session -AuthFlow BrowserSignIn -RetainedProfilePath $profile -SkipValidation
            Mock Invoke-M365BrowserAuthentication {
                [pscustomobject]@{ PortalWebSession = (Copy-M365PortalWebSession -WebSession $session); RetainedProfilePath = $null }
            } -ParameterFilter { $PrivateSession }
            $null = Connect-M365Portal -BrowserSignIn -PrivateSession -SkipValidation
            (Get-M365PortalConnectionStatus).ConnectionPresent | Should -BeTrue
            (Get-M365PortalConnectionStatus).RetainedBrowserProfile | Should -BeFalse
        }
    }
}
