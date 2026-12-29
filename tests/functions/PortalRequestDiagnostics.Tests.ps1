Describe 'M365 portal diagnostic policy' {
    It 'explicitly suppresses raw diagnostics at every stock web transport and Az token call' {
        $moduleRoot = Join-Path $PSScriptRoot '../../M365Internals'
        $violations = foreach ($file in Get-ChildItem -Path $moduleRoot -Recurse -File -Include '*.ps1','*.psm1') {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref] $null, [ref] $null)
            $calls = $ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -match '(?i)(?:^|\\)(?:Invoke-RestMethod|Invoke-WebRequest|irm|iwr|Get-AzAccessToken)$'
            }, $true)
            foreach ($call in $calls) {
                foreach ($setting in @('Debug', 'Verbose')) {
                    $parameter = @($call.CommandElements | Where-Object {
                        $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq $setting
                    })
                    if ($parameter.Count -ne 1 -or $parameter[0].Argument.Extent.Text -ne '$false') {
                        '{0}:{1} missing explicit -{2}:$false' -f $file.Name,$call.Extent.StartLineNumber,$setting
                    }
                }
            }
        }
        $violations | Should -BeNullOrEmpty
    }
}

InModuleScope M365Internals {
    Describe 'Safe portal diagnostics' {
        BeforeEach {
            $originalSession = $script:m365PortalSession
            $originalHeaders = $script:m365PortalHeaders
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{ AjaxSessionKey = 'synthetic-ajax-canary'; 'x-portal-routekey' = 'synthetic-route-canary' }
            Mock Update-M365PortalConnectionSettings { }
        }

        AfterEach {
            $script:m365PortalSession = $originalSession
            $script:m365PortalHeaders = $originalHeaders
        }

        It 'retains a safe status for REST failures without URL, header, body or provider text' {
            Mock Invoke-RestMethod {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
            }

            try {
                Invoke-M365AdminRestMethod -Uri 'https://admin.cloud.microsoft/?q=synthetic-query-canary' -Method Post -Body @{ data = 'synthetic-body-canary' } -Debug -Verbose -ErrorAction Stop | Out-Null
                throw 'Expected transport to fail.'
            }
            catch {
                $_.Exception.Message | Should -Be 'Failed to invoke M365 REST method (Post). HTTP 403 (Forbidden).'
                ($_ | Out-String) | Should -Not -Match 'synthetic-(provider|query|body|ajax|route)-canary'
            }
        }

        It 'formats a non-HTTP failure in strict scope without arbitrary message text' {
            $result = & {
                Set-StrictMode -Version Latest
                Get-M365SafeFailureDetail -Message 'synthetic-provider-canary'
            }

            $result | Should -Be 'No HTTP status was available.'
        }

        It 'classifies <Message> independently of display text and redacts provider details' -ForEach @(
            @{ Message = 'Unauthorized'; Code = 401; Reason = 'AccessDenied'; Detail = 'HTTP 401 (Unauthorized).' }
            @{ Message = 'Forbidden'; Code = 403; Reason = 'AccessDenied'; Detail = 'HTTP 403 (Forbidden).' }
            @{ Message = 'status code: 409 canary'; Code = 409; Reason = 'Conflict'; Detail = 'HTTP 409 (Conflict).' }
            @{ Message = 'HTTP error 599 canary'; Code = 599; Reason = 'Fallback'; Detail = 'HTTP 599 (Unknown).' }
            @{ Message = 'HTTP 302 then HTTP 403 canary'; Code = $null; Reason = 'Fallback'; Detail = 'HTTP 302 (Found).' }
            @{ Message = 'HTTP 600 canary'; Code = $null; Reason = 'Fallback'; Detail = 'No HTTP status was available.' }
            @{ Message = 'Forbidden canary'; Code = $null; Reason = 'Fallback'; Detail = 'No HTTP status was available.' }
            @{ Message = $null; Code = $null; Reason = 'Fallback'; Detail = $null }
        ) {
            $result = New-M365AdminUnavailableResultFromError -Name Test -Area settings -ErrorMessage $Message -DefaultReason Fallback
            $result.HttpStatusCode | Should -Be $Code
            $result.Reason | Should -BeExactly $Reason
            $result.Error | Should -BeExactly $Detail
            ConvertTo-Json -InputObject $result | Should -Not -Match 'canary'
        }

        It 'prefers service codes, then exception status, then explicit status over message text' {
            $exception = [System.Net.Http.HttpRequestException]::new('HTTP 404 canary', $null, [Net.HttpStatusCode]::Forbidden)
            $record = [System.Management.Automation.ErrorRecord]::new($exception, 'Test', 'InvalidOperation', $null)
            Get-M365SafeFailureDetail -ErrorRecord $record -HttpStatusCode 429 -ServiceCode 123 | Should -BeExactly 'Service error code: 123.'
            Get-M365SafeFailureDetail -ErrorRecord $record -HttpStatusCode 429 | Should -BeExactly 'HTTP 403 (Forbidden).'
            Get-M365SafeFailureDetail -Message 'HTTP 404 canary' -HttpStatusCode 429 | Should -BeExactly 'HTTP 429 (TooManyRequests).'
        }

        It 'uses the numeric status even when the safe summary changes' {
            Mock Get-M365SafeFailureDetail { 'Safe summary.' }
            $result = New-M365AdminUnavailableResultFromError -Name Test -Area settings -ErrorMessage 'HTTP 503 canary'
            $result.HttpStatusCode | Should -Be 503
            $result.Reason | Should -BeExactly 'Transient'
            $result.Error | Should -BeExactly 'Safe summary.'
        }

        It 'does not echo the cache key in a cache-hit diagnostic' {
            Mock Get-M365Cache {
                [pscustomobject]@{ NotValidAfter = (Get-Date).AddMinutes(5); Value = [pscustomobject]@{ Cached = $true } }
            }
            $records = @(Get-M365AdminPortalData -Path '/test' -CacheKey 'synthetic-cache-canary' -Verbose 4>&1)

            ($records | Where-Object Cached).Cached | Should -BeTrue
            ($records | Out-String) | Should -Match 'Using cached Microsoft 365 admin portal data'
            ($records | Out-String) | Should -Not -Match 'synthetic-cache-canary'
        }

        It 'retains the classification of unavailable responses without returning arbitrary provider text' {
            $result = New-M365AdminUnavailableResultFromError -Name 'Test' -Area 'settings' -ErrorMessage 'HTTP 429 https://example.invalid/?data=synthetic-query-canary'
            $result.HttpStatusCode | Should -Be 429
            $result.Reason | Should -Be 'Throttled'
            $result.Error | Should -Be 'HTTP 429 (TooManyRequests).'
            $result.SuggestedAction | Should -Match 'retry'
        }

        It 'distinguishes unsupported request content from tenant availability' {
            $result = New-M365AdminUnavailableResultFromError -Name 'Test' -Area 'settings' -ErrorMessage 'HTTP 415 (UnsupportedMediaType). synthetic-provider-canary'
            $result.HttpStatusCode | Should -Be 415
            $result.Reason | Should -Be 'UnsupportedMediaType'
            $result.SuggestedAction | Should -Match 'content type'
            $result.Error | Should -Be 'HTTP 415 (UnsupportedMediaType).'
        }

        It 'does not classify unrelated numbers as HTTP statuses' {
            $result = New-M365AdminUnavailableResultFromError -Name 'Test' -Area 'settings' -ErrorMessage 'Configuration item 429 was missing.'
            $result.HttpStatusCode | Should -BeNullOrEmpty
            $result.Reason | Should -Be 'TenantSpecific'
            $result.Error | Should -Be 'No HTTP status was available.'
        }

        It 'returns no parsed payload for an empty HTTP 204 response' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{ StatusCode = 204; Content = [byte[]]::new(0) }
            }

            $arguments = @{ Uri = 'https://example.invalid/'; SkipConnectionRefresh = $true; SkipAutoHeal = $true }

            @(Invoke-M365PortalRequest @arguments).Count | Should -Be 0
            (Invoke-M365PortalRequest @arguments -RawResponse).StatusCode | Should -Be 204
        }

        It 'does not rewrite the deliberately requested raw response' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{ Content = 'synthetic-body-canary'; Headers = @{ 'Content-Type' = 'text/plain' } }
            }

            $result = Invoke-M365PortalRequest -Uri 'https://example.invalid/' -RawResponse -SkipConnectionRefresh -SkipAutoHeal -Debug -Verbose
            $result.Content | Should -Be 'synthetic-body-canary'
        }

        It 'preserves the Graph bearer request and returns its data without adding diagnostics' {
            Mock Get-M365AdminAccessToken { [pscustomobject]@{ Token = 'synthetic-bearer-canary'; TenantId = $null } }
            Mock Invoke-RestMethod {
                if ($Headers.Authorization -ne 'Bearer synthetic-bearer-canary' -or $Headers.AjaxSessionKey -ne 'synthetic-ajax-canary') {
                    throw 'Expected the original synthetic request headers.'
                }
                [pscustomobject]@{ Value = 42 }
            }

            $result = Invoke-M365AdminGraphRequest -Uri 'https://example.invalid/' -AdminAppRequest '/homepage' -IncludeAuthorizationHeader -Debug -Verbose
            $result.Value | Should -Be 42
        }

        Context 'Enhanced Restore Graph batch' {
            BeforeEach {
                $script:originalRestoreConnection = $script:m365PortalConnection
                $script:m365PortalConnection = [pscustomobject]@{ TenantId = '11111111-1111-1111-1111-111111111111' }
                Mock Get-M365Cache { }
                Mock Set-M365Cache { }
                Mock Get-M365AdminAccessToken { throw 'Unexpected GraphAT lookup.' }
            }

            AfterEach {
                $script:m365PortalConnection = $script:originalRestoreConnection
                Remove-Variable originalRestoreConnection -Scope Script
            }

            It 'uses the portal tenant without GraphAT for HTTP <BatchStatus> count subresponses' -ForEach @(
                @{ BatchStatus = 503 }
                @{ BatchStatus = 200 }
            ) {
                Mock Invoke-RestMethod {
                    [pscustomobject]@{
                        responses = @(
                            @{ id = 'GetOffboardingSiteProtectionUnits'; status = $BatchStatus; body = '0' }
                            @{ id = 'GetOffboardingDriveProtectionUnits'; status = $BatchStatus; body = '2' }
                            @{ id = 'GetOffboardingMailboxProtectionUnits'; status = $BatchStatus; body = '7' }
                        )
                    }
                }

                $result = Get-M365AdminEnhancedRestoreStatus

                Should -Invoke Get-M365AdminAccessToken -Times 0
                Should -Invoke Invoke-RestMethod -Exactly -Times 1 -ParameterFilter {
                    $Uri -ceq 'https://admin.cloud.microsoft/fd/msgraph/beta/$batch' -and $Method -eq 'Post' -and
                    $WebSession -eq $script:m365PortalSession -and $Headers.AjaxSessionKey -eq 'synthetic-ajax-canary' -and
                    $Headers['x-adminapp-request'] -eq '/Settings/enhancedRestore' -and
                    $Headers['x-ms-mac-target-app'] -eq 'Graph' -and
                    $Headers['x-anchormailbox'] -eq 'TID:11111111-1111-1111-1111-111111111111' -and
                    -not $Headers.ContainsKey('Authorization') -and ($Body | ConvertFrom-Json).requests.Count -eq 3
                }
                $result.RawResponses.status | Should -Be @($BatchStatus, $BatchStatus, $BatchStatus)
                if ($BatchStatus -eq 503) {
                    ($null -eq $result.SiteOffboardingCount) | Should -BeTrue
                    ($null -eq $result.DriveOffboardingCount) | Should -BeTrue
                    ($null -eq $result.MailboxOffboardingCount) | Should -BeTrue
                    Should -Invoke Set-M365Cache -Times 0
                }
                else {
                    $result.SiteOffboardingCount | Should -Be 0
                    $result.DriveOffboardingCount | Should -Be 2
                    $result.MailboxOffboardingCount | Should -Be 7
                    Should -Invoke Set-M365Cache -Exactly -Times 2
                }
            }

            It 'stops before sending the batch if the connection refresh fails' {
                Mock Update-M365PortalConnectionSettings { throw 'Synthetic refresh failure.' }
                Mock Invoke-RestMethod { }

                {
                    Invoke-M365AdminGraphRequest -Path '/beta/$batch' -Method Post -AdminAppRequest '/Settings/enhancedRestore'
                } | Should -Throw 'Synthetic refresh failure.'
                Should -Invoke Invoke-RestMethod -Times 0
            }

            It 'exposes only safe HTTP details when the batch transport fails' {
                Mock Invoke-RestMethod {
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
                }

                { Get-M365AdminEnhancedRestoreStatus -ErrorAction Stop } |
                    Should -Throw 'Failed to retrieve M365 admin enhanced restore status: HTTP 403 (Forbidden).'
                Should -Invoke Set-M365Cache -Times 0
            }

            It 'keeps the GraphAT broker for <Case>' -ForEach @(
                @{ Case = 'explicit authorization'; Overrides = @{ IncludeAuthorizationHeader = $true } }
                @{ Case = 'a missing tenant'; Overrides = @{}; Tenant = $null }
                @{ Case = 'an invalid tenant'; Overrides = @{}; Tenant = 'invalid' }
                @{ Case = 'an empty GUID'; Overrides = @{}; Tenant = [guid]::Empty }
                @{ Case = 'another path'; Overrides = @{ Path = '/v1.0/$batch' } }
                @{ Case = 'an absolute path'; Overrides = @{ Path = 'https://admin.cloud.microsoft/fd/msgraph/beta/$batch' } }
                @{ Case = 'another method'; Overrides = @{ Method = 'Get' } }
                @{ Case = 'another context'; Overrides = @{ AdminAppRequest = '/homepage' } }
            ) {
                if ($_.ContainsKey('Tenant')) {
                    $script:m365PortalConnection.TenantId = $Tenant
                }
                $request = @{ Path = '/beta/$batch'; Method = 'Post'; AdminAppRequest = '/Settings/enhancedRestore' }
                foreach ($key in $Overrides.Keys) {
                    $request[$key] = $Overrides[$key]
                }
                Mock Get-M365AdminAccessToken {
                    [pscustomobject]@{ TenantId = '22222222-2222-2222-2222-222222222222'; Token = 'synthetic-bearer-canary' }
                }
                Mock Invoke-RestMethod { $Headers }

                $sent = Invoke-M365AdminGraphRequest @request

                Should -Invoke Get-M365AdminAccessToken -Exactly -Times 1 -ParameterFilter { $TokenType -eq 'GraphAT' }
                $sent['x-anchormailbox'] | Should -Be 'TID:22222222-2222-2222-2222-222222222222'
                if ($request.IncludeAuthorizationHeader) {
                    $sent.Authorization | Should -Be 'Bearer synthetic-bearer-canary'
                }
                else {
                    $sent.ContainsKey('Authorization') | Should -BeFalse
                }
            }
        }

        It 'sanitizes a direct credential-provider transport failure at the public boundary' {
            Mock Invoke-M365CredentialAuthentication {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Unauthorized)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
            }

            $dummyPassword = ConvertTo-SecureString 'synthetic-password' -AsPlainText -Force
            $credential = [pscredential]::new('unit-test@example.invalid', $dummyPassword)
            try {
                Connect-M365Portal -Credential $credential -Debug -Verbose -ErrorAction Stop | Out-Null
                throw 'Expected the mocked provider to fail.'
            }
            catch {
                $_.Exception.Message | Should -Be 'Microsoft 365 portal sign-in request failed. HTTP 401 (Unauthorized).'
                ($_ | Out-String) | Should -Not -Match 'synthetic-(provider-canary|password)'
            }
        }

        It 'uses numeric HTTP <Status> through the real app-setting wrappers' -TestCases @(
            @{ Status = 400; Phrase = 'BadRequest' }
            @{ Status = 404; Phrase = 'NotFound' }
        ) {
            param($Status, $Phrase)
            Mock Get-M365Cache { }
            Mock Clear-M365Cache { }
            Mock Invoke-WebRequest {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]$Status)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
            }

            $result = Get-M365AdminAppSetting -Name OfficeScripts -Force -ErrorAction Stop

            $result.DataBacked | Should -BeFalse
            $result.HttpStatusCode | Should -Be $Status
            $result.Reason | Should -Be 'ProvisioningOrLicensing'
            $result.Error | Should -Be "HTTP $Status ($Phrase)."
        }

        It 'does not broaden app-setting fallback to a transport authorization failure' {
            Mock Get-M365Cache { }
            Mock Clear-M365Cache { }
            Mock Invoke-WebRequest {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-provider-canary', $response)
            }

            { Get-M365AdminAppSetting -Name OfficeScripts -Force -ErrorAction Stop } | Should -Throw '*HTTP 403 (Forbidden).*'
        }

        It 'does not interpret an incidental number as an unavailable app-setting status' {
            Mock Get-M365AdminPortalData { throw 'Synthetic configuration item 404 could not be parsed.' }

            { Get-M365AdminAppSetting -Name OfficeScripts -Force -ErrorAction Stop } | Should -Throw '*configuration item 404*'
        }

        It 'keeps only the allowed browser origin in the shared Browser and SSO diagnostic context' {
            Mock Get-M365BrowserTargetList {
                [pscustomobject]@{
                    type = 'page'
                    id = 'flow'
                    url = 'https://login.microsoftonline.com/synthetic-path?field=synthetic-query#synthetic-fragment'
                    title = 'synthetic-title'
                    webSocketDebuggerUrl = 'ws://127.0.0.1:1/devtools'
                }
            }

            $context = Get-M365BrowserPreferredTargetContext -Port 1 -TargetId 'flow'
            $context.Description | Should -Be 'https://login.microsoftonline.com'
            $context.PSObject.Properties.Name | Should -Not -Contain 'Title'
            $context.PSObject.Properties.Name | Should -Not -Contain 'Url'
            $context.WebSocketUrl | Should -Be 'ws://127.0.0.1:1/devtools'
        }

        It 'omits unsupported browser origins and callback data' -TestCases @(
            @{ CandidateUrl = 'https://synthetic-host.example.invalid/?field=synthetic-query' }
            @{ CandidateUrl = 'https://login.microsoftonline.com.example.invalid/?field=synthetic-query' }
            @{ CandidateUrl = 'https://synthetic-user@login.microsoftonline.com/?field=synthetic-query' }
            @{ CandidateUrl = 'https://login.microsoftonline.com:444/?field=synthetic-query' }
            @{ CandidateUrl = 'msauth://synthetic-host/synthetic-path?field=synthetic-query' }
            @{ CandidateUrl = 'http://login.microsoftonline.com/?field=synthetic-query' }
        ) {
            param($CandidateUrl)
            Format-M365BrowserTargetDescription -Url $CandidateUrl | Should -Be 'unrecognized origin'
        }

        It 'retains safe handoff context without leaking the provider response URL or title' {
            Mock Invoke-WebRequest {
                if ($Uri -like 'https://admin.cloud.microsoft/login*') {
                    return [pscustomobject]@{ Headers = @{ Location = 'https://login.microsoftonline.com/common/oauth2/authorize?probe=synthetic-query-canary' }; Content = ''; BaseResponse = [pscustomobject]@{} }
                }

                [pscustomobject]@{
                    Content = '<html><title>synthetic-title-canary</title><script>$Config = {"pgid":"Unexpected","sErrorCode":"50058"};</script></html>'
                    BaseResponse = [pscustomobject]@{ ResponseUri = [uri]'https://login.microsoftonline.com/common/oauth2/authorize?probe=synthetic-query-canary' }
                }
            }

            try {
                Complete-M365AdminPortalSignIn -WebSession $script:m365PortalSession -UserAgent 'Unit test' -Debug -Verbose -ErrorAction Stop | Out-Null
                throw 'Expected incomplete sign-in handoff to fail.'
            }
            catch {
                $_.Exception.Message | Should -Match 'Missing response fields'
                $_.Exception.Message | Should -Match 'Service error code: 50058'
                ($_ | Out-String) | Should -Not -Match 'synthetic-(query|title)-canary'
            }
        }
    }
}
