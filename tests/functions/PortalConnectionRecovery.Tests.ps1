Describe 'Public portal connection recovery' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../M365Internals/M365Internals.psd1"
        function New-RecoverySession([string]$Account) {
            $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $session.UserAgent = "fixture-$Account"
            $session.Headers['X-Fixture'] = $Account
            $cookies = @{
                RootAuthToken = "root-$Account"
                SPAAuthCookie = "spa-$Account"
                OIDCAuthCookie = "oidc-$Account"
                's.userid' = "$Account@example.test"
                's.SessID' = "session-$Account"
                's.UserTenantId' = '11111111-1111-1111-1111-111111111111'
                's.AjaxSessionKey' = "ajax-$Account"
                'x-portal-routekey' = "route-$Account"
                UserLoginRef = '%2Fhomepage'
            }
            foreach ($cookie in $cookies.GetEnumerator()) {
                $session.Cookies.Add([Net.Cookie]::new($cookie.Key, $cookie.Value, '/', 'admin.cloud.microsoft'))
            }
            $session
        }
    }

    BeforeEach {
        $alice = New-RecoverySession alice
        $bob = New-RecoverySession bob
        Mock Invoke-WebRequest -ModuleName M365Internals {
            throw "Unexpected fixture request: $Method $Uri"
        }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter {
            $Method -eq 'Get' -and ([uri]$Uri).AbsolutePath -eq '/admin/api/settings/company/copilotpolicy/pin'
        } {
            $username = $WebSession.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')['s.userid'].Value
            $policy = if ($username -eq 'alice@example.test') { 1 } else { 2 }
            @{
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'application/json' }
                Content = @{ CopilotPinningPolicy = $policy; Owner = $username } | ConvertTo-Json -Compress
            }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals { throw "Unexpected fixture request: $Method $Uri" }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter {
            $Method -eq 'Post' -and ([uri]$Uri).AbsolutePath -eq '/admin/api/settings/company/copilotpolicy/pin'
        } {
            @{ Success = $true }
        }
        $original = Connect-M365Portal -WebSession $alice -UserAgent fixture-alice -SkipValidation
        $original.Username | Should -Be 'alice@example.test'
    }

    It 'preserves Alice and her cached policy after a failed <Candidate> reconnect' -ForEach @(
        @{ Candidate = 'independent' }
        @{ Candidate = 'active-session' }
    ) {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter {
            ([uri]$Uri).AbsolutePath -eq '/adminportal/home/ClassicModernAdminDataStream'
        } {
            $WebSession.Cookies.Add([Net.Cookie]::new('s.userid', 'changed@example.test', '/', 'admin.cloud.microsoft'))
            $WebSession.Headers['X-Fixture'] = 'changed'
            throw [System.Net.Http.HttpRequestException]::new('Synthetic validation failure', $null, [Net.HttpStatusCode]::Forbidden)
        }

        (Get-M365AdminCopilotPinPolicy -Raw).Owner | Should -Be 'alice@example.test'
        $replacement = if ($Candidate -eq 'independent') { $bob } else { $alice }
        { Connect-M365Portal -WebSession $replacement -UserAgent 'candidate-agent' -ErrorAction Stop } |
            Should -Throw '*HTTP 403*'

        $cached = Get-M365AdminCopilotPinPolicy -Raw
        $cached.Owner | Should -Be 'alice@example.test'
        $cached.CopilotPinningPolicy | Should -Be 1
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            ([uri]$Uri).AbsolutePath -eq '/admin/api/settings/company/copilotpolicy/pin'
        }
        $alice.UserAgent | Should -Be 'fixture-alice'
        $alice.Headers['X-Fixture'] | Should -Be 'alice'
        $alice.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')['s.userid'].Value | Should -Be 'alice@example.test'
        (Get-M365AdminCopilotPinPolicy -Raw -Force).Owner | Should -Be 'alice@example.test'
    }

    It 'keeps the cache during refresh and reads Bob data after a same-tenant account switch' {
        (Get-M365AdminCopilotPinPolicy -Raw).Owner | Should -Be 'alice@example.test'
        (Get-M365AdminCopilotPinPolicy -Raw).CopilotPinningPolicy | Should -Be 1
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1

        $connection = Connect-M365Portal -WebSession $bob -SkipValidation
        $connection.TenantId | Should -Be $original.TenantId
        $connection.Username | Should -Be 'bob@example.test'
        $connection.SessionId | Should -Be 'session-bob'
        $policy = Get-M365AdminCopilotPinPolicy -Raw
        $policy.Owner | Should -Be 'bob@example.test'
        $policy.CopilotPinningPolicy | Should -Be 2
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 2
    }

    It 'stops before writing or reading back when the account switches after pin policy preflight' {
        $settings = @{ CopilotPinningPolicy = 0 }
        Mock Merge-M365AdminSettingsPayload -ModuleName M365Internals {
            $CurrentSettings.Owner | Should -Be 'alice@example.test'
            $null = Connect-M365Portal -WebSession $bob -SkipValidation
            $Settings
        }

        $failure = try {
            $null = Set-M365AdminCopilotPinPolicy -Settings $settings -PassThru -Confirm:$false -ErrorAction Stop
        }
        catch { $_ }
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter { $Method -eq 'Get' }
        $failure.Exception.Message | Should -BeLike '*connection changed*new invocation*'
        (Get-M365AdminCopilotPinPolicy -Raw).Owner | Should -Be 'bob@example.test'
    }

    It 'stops a connector update when the connection changes between its preflight reads' {
        Mock Get-M365AdminCopilotConnector -ModuleName M365Internals {
            if ($Name -eq 'Connections') {
                $null = Connect-M365Portal -WebSession $bob -SkipValidation
                return @{ connections = @(@{ connectionId = 'c1'; connectionName = 'Alice Connector' }) }
            }
            @{ LogicalId = 'all'; Payload = '{"Entities":[]}' }
        }
        { Set-M365AdminCopilotConnector -ConnectionId c1 -Enabled $false -PassThru -Confirm:$false -ErrorAction Stop } |
            Should -Throw '*connection changed*new invocation*'
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'dispatches <Writes> writes with WhatIf set to <DryRun>' -ForEach @(
        @{ Writes = 1; DryRun = $false }
        @{ Writes = 0; DryRun = $true }
    ) {
        $null = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -WhatIf:$DryRun -Confirm:$false
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times $Writes -ParameterFilter { $Method -eq 'Post' }
    }

    It 'rejects a same-tenant reconnect during the <Setter> baseline' -ForEach @(
        @{ Setter = 'Set-M365AdminAgentFrontierAccess'; Arguments = @{} }
        @{ Setter = 'Set-M365AdminAppSetting'; Arguments = @{ Name = 'Bookings' } }
        @{ Setter = 'Set-M365AdminCompanySetting'; Arguments = @{ Name = 'Theme' } }
        @{ Setter = 'Set-M365AdminMicrosoft365GroupSetting'; Arguments = @{ Name = 'GuestAccess' } }
        @{ Setter = 'Set-M365AdminPeopleSetting'; Arguments = @{ Name = 'Pronouns' } }
        @{ Setter = 'Set-M365AdminSecuritySetting'; Arguments = @{ Name = 'SecurityDefaults' } }
    ) {
        Mock Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals {
            $null = Connect-M365Portal -WebSession $bob -SkipValidation
            [pscustomobject]@{ Owner = 'alice' }
        }
        Mock Merge-M365AdminSettingsPayload -ModuleName M365Internals { throw 'Unexpected merge' }

        { & $Setter @Arguments -Settings @{ Enabled = $true } -Confirm:$false -ErrorAction SilentlyContinue } |
            Should -Throw '*connection changed*new invocation*'
        Should -Invoke Merge-M365AdminSettingsPayload -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'refuses an alternate session for a guarded write without replacing the active session' {
        $expected = InModuleScope M365Internals { Get-M365AdminSettingsWriteContext }
        { Invoke-M365AdminRestMethod -Path '/admin/api/test' -Method Post -Body @{} -ExpectedConnection $expected -WebSession $bob } |
            Should -Throw '*require the active*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        (Get-M365AdminCopilotPinPolicy -Raw).Owner | Should -Be 'alice@example.test'
    }

    It 'rejects tenant drift discovered only by the REST refresh' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '22222222-2222-2222-2222-222222222222', '/', 'admin.cloud.microsoft'))
            @{ Headers = @{ 'Content-Type' = 'application/json' }; Content = '{"Owner":"alice"}' }
        }
        Mock Clear-M365Cache -ModuleName M365Internals {}

        { Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ Enabled = $true } -PassThru -Confirm:$false } |
            Should -Throw '*connection changed*new invocation*'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Exactly -Times 0
    }

    It 'preserves nested baseline and overlay values through a healthy refresh and REST serialization' {
        $nested = @{ Items = @('one') }
        foreach ($i in 1..13) { $nested = @{ Child = $nested } }
        $json = ConvertTo-Json -InputObject @{ Existing = $nested } -Depth 30
        Mock Invoke-WebRequest -ModuleName M365Internals {
            @{ Headers = @{ 'Content-Type' = 'application/json' }; Content = $json }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals { $Body }

        $wire = Set-M365AdminCompanySetting -Name Theme -Settings @{ Added = $nested } -Confirm:$false
        $wire | Should -BeOfType [string]
        $payload = ConvertFrom-Json -InputObject $wire
        foreach ($key in 'Existing', 'Added') {
            $value = $payload.$key
            foreach ($i in 1..13) { $value = $value.Child }
            $value.Items | Should -HaveCount 1
            $value.Items[0] | Should -Be 'one'
        }
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter { $Method -eq 'Put' }
    }

    It 'checks the generation again after serializing the final body' {
        $value = [pscustomobject]@{}
        $value | Add-Member -MemberType ScriptProperty -Name Owner -Value {
            $null = Connect-M365Portal -WebSession $bob -SkipValidation
            'alice'
        }.GetNewClosure()

        { Set-M365AdminCopilotPinPolicy -Settings @{ Added = $value } -Confirm:$false } |
            Should -Throw '*connection changed*new invocation*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'blocks serialization-time in-place tenant drift at cookie path <CookiePath>' -ForEach @(
        @{ CookiePath = '/' }
        @{ CookiePath = '/admin/api/settings/company/copilotpolicy' }
    ) {
        $generationBefore = InModuleScope M365Internals { $script:m365PortalConnectionGeneration }
        $value = [pscustomobject]@{}
        $value | Add-Member -MemberType ScriptProperty -Name Owner -Value {
            $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '22222222-2222-2222-2222-222222222222', $CookiePath, 'admin.cloud.microsoft'))
            'alice'
        }.GetNewClosure()
        Mock Clear-M365Cache -ModuleName M365Internals {}

        { Set-M365AdminCopilotPinPolicy -Settings @{ Added = $value } -PassThru -Confirm:$false -ErrorAction SilentlyContinue } |
            Should -Throw '*request tenant cookie conflicts*'
        InModuleScope M365Internals { $script:m365PortalConnectionGeneration } | Should -Be $generationBefore
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Exactly -Times 0
    }

    It 'dispatches once from an isolated cookie jar and accepts opaque or out-of-scope cookies' {
        Mock Invoke-RestMethod -ModuleName M365Internals {
            [object]::ReferenceEquals($WebSession.Cookies, $alice.Cookies) | Should -BeFalse
            $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '22222222-2222-2222-2222-222222222222', '/', 'admin.cloud.microsoft'))
            $applicableCookies = $WebSession.Cookies.GetCookies([uri]$Uri)
            @($applicableCookies | Where-Object Name -eq 's.UserTenantId' | ForEach-Object Value) |
                Should -Contain 'opaque-tenant'
            @($applicableCookies | Where-Object Name -eq 's.UserTenantId' | ForEach-Object Value) |
                Should -Not -Contain '22222222-2222-2222-2222-222222222222'
            $Headers['x-portal-routekey'] | Should -Be 'route-alice'
            $WebSession.MaximumRetryCount | Should -Be 0
            [pscustomobject]@{ Success = $true }
        } -ParameterFilter { $Method -eq 'Post' }

        $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', 'opaque-tenant', '/admin/api/settings/company/copilotpolicy', 'admin.cloud.microsoft'))
        $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '22222222-2222-2222-2222-222222222222', '/elsewhere', 'admin.cloud.microsoft'))
        $alice.MaximumRetryCount = 2
        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -Confirm:$false

        $result.Success | Should -BeTrue
        $alice.MaximumRetryCount | Should -Be 2
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
    }

    It 'rejects an explicit Cookie header from <Source> with Keys header set to <HasKeysHeader>' -ForEach @(
        @{ Source = 'request headers'; HasKeysHeader = $false }
        @{ Source = 'session headers'; HasKeysHeader = $false }
        @{ Source = 'request headers'; HasKeysHeader = $true }
        @{ Source = 'session headers'; HasKeysHeader = $true }
    ) {
        $headers = @{}
        if ($HasKeysHeader -and $Source -eq 'request headers') { $headers['Keys'] = 'fixture' }
        if ($HasKeysHeader -and $Source -eq 'session headers') { $alice.Headers['Keys'] = 'fixture' }
        if ($Source -eq 'request headers') {
            $headers['cOoKiE'] = 's.UserTenantId=22222222-2222-2222-2222-222222222222'
        }
        else {
            $alice.Headers['cOoKiE'] = 's.UserTenantId=22222222-2222-2222-2222-222222222222'
        }
        $expected = InModuleScope M365Internals { Get-M365AdminSettingsWriteContext }

        { Invoke-M365AdminRestMethod -Path '/admin/api/test' -Method Post -Body @{} -Headers $headers -ExpectedConnection $expected } |
            Should -Throw '*explicit Cookie header*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'recognizes quoted tenant GUIDs and applies the request path scope' -ForEach @(
        @{ CookiePath = '/admin/api/settings/company/copilotpolicy'; Dispatch = $false }
        @{ CookiePath = '/elsewhere'; Dispatch = $true }
    ) {
        $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '"22222222-2222-2222-2222-222222222222"', $CookiePath, 'admin.cloud.microsoft'))

        $write = { Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -Confirm:$false }
        if ($Dispatch) {
            (& $write).Success | Should -BeTrue
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        }
        else {
            $write | Should -Throw '*request tenant cookie conflicts*'
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        }
    }

    It 'publishes rotated Ajax cookies for PassThru while preserving concurrent cookie changes' {
        $alice.Cookies.Add([Net.Cookie]::new('ExpiredByWrite', 'old', '/', 'admin.cloud.microsoft'))
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $WebSession.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', 'ajax-rotated', '/', 'admin.cloud.microsoft'))
            $WebSession.Cookies.Add([Net.Cookie]::new('s.SessID', 'session-response', '/', 'admin.cloud.microsoft'))
            $WebSession.Cookies.GetCookies([uri]$Uri)['ExpiredByWrite'].Expired = $true
            $alice.Cookies.Add([Net.Cookie]::new('s.SessID', 'session-concurrent', '/', 'admin.cloud.microsoft'))
            $alice.Cookies.Add([Net.Cookie]::new('Unrelated', 'concurrent', '/', 'admin.cloud.microsoft'))
            @{ Success = $true }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter {
            $Headers['AjaxSessionKey'] -eq 'ajax-rotated'
        } {
            $WebSession.Cookies.GetCookies([uri]$Uri)['s.AjaxSessionKey'].Value | Should -Be 'ajax-rotated'
            @{ Headers = @{ 'Content-Type' = 'application/json' }; Content = '{"CopilotPinningPolicy":0}' }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        $result.CopilotPinningPolicy | Should -Be 0
        $cookies = $alice.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')
        $cookies['s.SessID'].Value | Should -Be 'session-concurrent'
        $cookies['Unrelated'].Value | Should -Be 'concurrent'
        $cookies['ExpiredByWrite'] | Should -BeNullOrEmpty
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Headers['AjaxSessionKey'] -eq 'ajax-rotated'
        }
    }

    It 'keeps the confirmed write result without publishing or reading back after reconnect' {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $WebSession.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', 'ajax-rotated', '/', 'admin.cloud.microsoft'))
            $null = Connect-M365Portal -WebSession $bob -SkipValidation
            @{ Success = $true }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        $result.Success | Should -BeTrue
        $alice.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')['s.AjaxSessionKey'].Value | Should -Be 'ajax-alice'
        $bob.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')['s.AjaxSessionKey'].Value | Should -Be 'ajax-bob'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1
    }

    It 'preserves the confirmed write result and leaves cookies alone on <Drift>' -ForEach @(
        @{ Drift = 'in-place tenant drift during transport' }
        @{ Drift = 'a response cookie for a different tenant' }
    ) {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $WebSession.Cookies.Add([Net.Cookie]::new('s.AjaxSessionKey', 'ajax-rotated', '/', 'admin.cloud.microsoft'))
            $jar = if ($Drift -eq 'in-place tenant drift during transport') { $alice.Cookies } else { $WebSession.Cookies }
            $jar.Add([Net.Cookie]::new('s.UserTenantId', '"22222222-2222-2222-2222-222222222222"', '/admin/api', 'admin.cloud.microsoft'))
            @{ Success = $true }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -Confirm:$false
        $result.Success | Should -BeTrue
        $alice.Cookies.GetCookies([uri]'https://admin.cloud.microsoft/')['s.AjaxSessionKey'].Value | Should -Be 'ajax-alice'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
    }

    It 'returns the confirmed singleton array and skips PassThru after drift at <CookiePath>' -ForEach @(
        @{ CookiePath = '/' }
        @{ CookiePath = '/admin/api/settings/company/copilotpolicy/pin' }
    ) {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '"22222222-2222-2222-2222-222222222222"', $CookiePath, 'admin.cloud.microsoft'))
            ,@([pscustomobject]@{ Success = $true })
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        ($result -is [array]) | Should -BeTrue
        $result | Should -HaveCount 1
        $result[0].Success | Should -BeTrue
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1
    }

    It 'preserves a singleton array from guarded REST transport' {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            ,@([pscustomobject]@{ Success = $true })
        }
        $expected = InModuleScope M365Internals { Get-M365AdminSettingsWriteContext }

        $result = Invoke-M365AdminRestMethod -Path '/admin/api/test' -Method Post -Body @{} -ExpectedConnection $expected
        ($result -is [array]) | Should -BeTrue
        $result | Should -HaveCount 1
        $result[0].Success | Should -BeTrue
    }

    It 'keeps PassThru when tenant drift is outside the readback cookie scope' {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '"22222222-2222-2222-2222-222222222222"', '/elsewhere', 'admin.cloud.microsoft'))
            @{ Success = $true }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        $result.Owner | Should -Be 'alice@example.test'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 2
    }

    It 'skips connector PassThru after drift scoped to the connector inventory endpoint' {
        Mock Get-M365AdminCopilotConnector -ModuleName M365Internals {
            @{ connections = @(@{ connectionId = 'c1'; connectionName = 'Alice Connector' }) }
        }
        Mock Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals {
            @{ LogicalId = 'all'; Payload = '{"Entities":[]}' }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $alice.Cookies.Add([Net.Cookie]::new('s.UserTenantId', '22222222-2222-2222-2222-222222222222', '/fd/mssearchconnectors', 'admin.cloud.microsoft'))
            @{ Success = $true }
        }

        $result = Set-M365AdminCopilotConnector -ConnectionId c1 -Enabled $false -PassThru -Confirm:$false
        $result.Success | Should -BeTrue
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
    }

    It 'returns the confirmed response when the local readback refresh changes <Change>' -ForEach @(
        @{ Change = 'tenant' }
        @{ Change = 'generation' }
        @{ Change = 'effective Cookie header' }
        @{ Change = 'session Cookie header' }
        @{ Change = 'effective Cookie and Keys headers' }
        @{ Change = 'session Cookie and Keys headers' }
    ) {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            ,@([pscustomobject]@{ Success = $true })
        }
        Mock Update-M365PortalConnectionSettings -ModuleName M365Internals {}
        Mock Update-M365PortalConnectionSettings -ModuleName M365Internals -ParameterFilter { $SkipBootstrap } {
            InModuleScope M365Internals -Parameters @{ Change = $Change } {
                switch ($Change) {
                    'tenant' { $script:m365PortalConnection.TenantId = '22222222-2222-2222-2222-222222222222' }
                    'generation' { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
                    'effective Cookie header' { $script:m365PortalHeaders['cOoKiE'] = 's.UserTenantId=unverified' }
                    'session Cookie header' { $script:m365PortalSession.Headers['cOoKiE'] = 's.UserTenantId=unverified' }
                    'effective Cookie and Keys headers' {
                        $script:m365PortalHeaders['cOoKiE'] = 's.UserTenantId=unverified'
                        $script:m365PortalHeaders['Keys'] = 'fixture'
                    }
                    'session Cookie and Keys headers' {
                        $script:m365PortalSession.Headers['cOoKiE'] = 's.UserTenantId=unverified'
                        $script:m365PortalSession.Headers['Keys'] = 'fixture'
                    }
                }
            }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        ($result -is [array]) | Should -BeTrue
        $result | Should -HaveCount 1
        $result[0].Success | Should -BeTrue
        Should -Invoke Update-M365PortalConnectionSettings -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter { $SkipBootstrap }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1

        # The operation-local context has ended, so an ordinary GET still refreshes and dispatches.
        (Get-M365AdminCopilotPinPolicy -Force -Raw).Owner | Should -Be 'alice@example.test'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 2
    }

    It 'skips the second connector readback GET when the first adds a conflicting scoped cookie' {
        Mock Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals {
            @{ LogicalId = 'all'; Payload = '{"Entities":[]}' }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            @{ Success = $true }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -like '*/connections/v2' } {
            if ($MaximumRedirection -eq 0) {
                # Only the guarded GET uses a single attempt.
                $WebSession.Cookies.Add([Net.Cookie]::new(
                    's.UserTenantId', '22222222-2222-2222-2222-222222222222',
                    '/fd/ssms', 'admin.cloud.microsoft'
                ))
            }
            @{
                Headers = @{ 'Content-Type' = 'application/json' }
                Content = '{"connections":[{"connectionId":"c1","connectionName":"Alice Connector"}]}'
            }
        }

        $result = Set-M365AdminCopilotConnector -ConnectionId c1 -Enabled $false -PassThru -Confirm:$false
        $result.Success | Should -BeTrue
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 2
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            ([uri]$Uri).AbsolutePath -like '*/connections/v2' -and $MaximumRedirection -eq 0
        }
    }

    It 'disables bootstrap and retry when the write leaves incomplete readback routing cookies' {
        Mock Invoke-M365PortalPostLandingBootstrap -ModuleName M365Internals { throw 'Unexpected bootstrap' }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { $Method -eq 'Post' } {
            $WebSession.Cookies.GetCookies([uri]$Uri)['x-portal-routekey'].Expired = $true
            @{ Success = $true }
        }

        $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false
        $result.Owner | Should -Be 'alice@example.test'
        Should -Invoke Invoke-M365PortalPostLandingBootstrap -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $MaximumRedirection -eq 0 -and $MaximumRetryCount -eq 0
        }
    }

    It 'ignores a same-named host global during an ordinary GET under StrictMode' {
        $previous = Get-Variable -Name m365SettingsReadbackContext -Scope Global -ErrorAction Ignore
        $previousValue = if ($previous) { $previous.Value }
        try {
            $global:m365SettingsReadbackContext = @{ Skipped = $true }
            & {
                Set-StrictMode -Version Latest
                (Get-M365AdminCopilotPinPolicy -Raw -Force).Owner | Should -Be 'alice@example.test'
            }
        }
        finally {
            if ($previous) {
                $global:m365SettingsReadbackContext = $previousValue
            }
            else {
                Remove-Variable -Name m365SettingsReadbackContext -Scope Global
            }
        }

        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 0 -ParameterFilter { $MaximumRedirection -eq 0 }
    }

    It 'keeps the connect-first error in a fresh module even with a same-named host global' {
        $shell = [powershell]::Create()
        try {
            $modulePath = Join-Path $PSScriptRoot '../../M365Internals/M365Internals.psd1'
            $null = $shell.AddScript({
                param($ModulePath)

                $global:m365SettingsReadbackContext = @{ Skipped = $true }
                $module = Import-Module $ModulePath -PassThru -ErrorAction Stop
                try {
                    & $module { Get-M365PortalTenantId -ErrorAction Stop }
                }
                catch {
                    $_.Exception.Message
                }
            }).AddArgument($modulePath)
            $message = $shell.Invoke()
            $shell.Streams.Error | Should -BeNullOrEmpty
            $message | Should -BeLike '*Run Connect-M365Portal first*'
        }
        finally {
            $shell.Dispose()
        }
    }

    It 'restores the outer readback context when a nested readback throws' {
        InModuleScope M365Internals {
            $expected = Get-M365AdminSettingsWriteContext
            $path = '/admin/api/settings/company/copilotpolicy/pin'
            $result = Invoke-M365AdminSettingsReadback -ExpectedConnection $expected -RequestPath $path -Readback {
                $outer = $script:m365SettingsReadbackContext
                {
                    Invoke-M365AdminSettingsReadback -ExpectedConnection $expected -RequestPath $path -Readback {
                        [object]::ReferenceEquals($outer, $script:m365SettingsReadbackContext) | Should -BeFalse
                        throw 'Nested readback fixture failure'
                    }
                } | Should -Throw '*Nested readback fixture failure*'
                [object]::ReferenceEquals($outer, $script:m365SettingsReadbackContext) | Should -BeTrue
                'outer result'
            }

            $result | Should -Be 'outer result'
            $script:m365SettingsReadbackContext | Should -BeNullOrEmpty
        }
    }

    It 'terminates on final JSON depth warnings before dispatch' {
        $nested = @{ Leaf = 'keep' }
        foreach ($i in 1..102) { $nested = @{ Child = $nested } }
        Mock Clear-M365Cache -ModuleName M365Internals {}

        { Set-M365AdminCopilotPinPolicy -Settings @{ Added = $nested } -Confirm:$false -WarningAction SilentlyContinue -ErrorAction SilentlyContinue } |
            Should -Throw '*depth*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Exactly -Times 0
    }
}
