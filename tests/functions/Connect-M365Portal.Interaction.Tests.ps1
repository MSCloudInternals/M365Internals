InModuleScope M365Internals {
    Describe 'Interactive account selection required during portal authorization' {
        BeforeEach {
            $script:originalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:originalConnection = [pscustomobject]@{ TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
            $script:m365PortalSession = $script:originalSession
            $script:m365PortalConnection = $script:originalConnection
            $script:authorizationPage = ''
            Mock Invoke-M365SsoAuthentication { throw 'Unexpected automatic SSO' }
            Mock Invoke-M365BrowserAuthentication { throw 'Unexpected automatic sign-in' }
            Mock Set-M365PortalConnectionSettings { throw 'Unexpected publication' }
            Mock Invoke-M365PortalPostLandingBootstrap { throw 'Unexpected landing' }
            Mock Invoke-WebRequest {
                if ($Method -ne 'Get') { throw 'Unexpected submission' }
                switch (([uri]$Uri).AbsolutePath) {
                    '/error' { return }
                    '/login' {
                        return [pscustomobject]@{ Headers = @{ Location = 'https://example.invalid/authorize' }; Content = '' }
                    }
                    '/authorize' {
                        return [pscustomobject]@{ Headers = @{}; Content = $script:authorizationPage }
                    }
                    default { throw 'Unexpected navigation' }
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365PortalConnection = $null
            $script:originalSession = $null
            $script:originalConnection = $null
            $script:authorizationPage = $null
        }

        It 'reports a safe interactive retry on <Route> and preserves the original connection' -ForEach @(
            @{ Route = 'default explicit ESTS'; Code = 160011; Options = @{} }
            @{ Route = 'tenant-specific explicit ESTS'; Code = '160011'; Options = @{ TenantId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' } }
        ) {
            $config = @{
                pgid = 'ConvergedSignIn'
                sErrorCode = $Code
                arrSessions = @(@{ id = 'private-session-marker' })
                urlLogin = '/unexpected?value=private-url-marker'
            }
            $script:authorizationPage = '$Config = ' + ($config | ConvertTo-Json -Compress)
            $failure = { Connect-M365Portal -EstsAuthCookieValue fixture-marker @Options } |
                Should -Throw -ErrorId 'M365PortalInteractionRequired*' -PassThru
            $failure.Exception.Message | Should -Match '160011.*Connect-M365Portal -Browser'
            $failure.Exception.Message | Should -Not -Match 'private-|fixture-marker|bbbbbbbb|https:'
            Should -Invoke Invoke-WebRequest -Exactly -Times 3
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Times 0
            Should -Invoke Set-M365PortalConnectionSettings -Times 0
            [object]::ReferenceEquals($script:m365PortalSession, $script:originalSession) | Should -BeTrue
            [object]::ReferenceEquals($script:m365PortalConnection, $script:originalConnection) | Should -BeTrue
        }

        It 'stops a session-based handoff without a second attempt after an account rejection' {
            $script:authorizationPage = '$Config = {"sErrorCode":160011}'
            $candidate = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            { Connect-M365AuthArtifactSet -EstsWebSession $candidate -EstsAuthCookieValue 'fixture-marker' } |
                Should -Throw -ErrorId 'M365PortalInteractionRequired*'
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Set-M365PortalConnectionSettings -Times 0
        }

        It 'keeps an unrelated or malformed response generic for <Scenario>' -ForEach @(
            @{ Scenario = 'different code'; Page = '$Config = {"sErrorCode":16001}' }
            @{ Scenario = 'unstructured text'; Page = 'private-marker 160011' }
            @{ Scenario = 'missing code'; Page = '$Config = {"message":"160011-private-marker"}' }
            @{ Scenario = 'array'; Page = '$Config = {"sErrorCode":[160011]}' }
            @{ Scenario = 'text with a numeric prefix'; Page = '$Config = {"sErrorCode":"160011-private-marker"}' }
        ) {
            $script:authorizationPage = $Page
            $failure = { Connect-M365Portal -EstsAuthCookieValue fixture-marker } | Should -Throw -ExpectedMessage 'ESTS authentication failed*' -PassThru
            $failure.Exception.Message | Should -Not -Match '160011|private-marker|fixture-marker'
            Should -Invoke Set-M365PortalConnectionSettings -Times 0
        }
    }
}
