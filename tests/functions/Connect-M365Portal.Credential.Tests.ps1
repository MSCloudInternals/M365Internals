Describe 'Connect-M365Portal password authentication' {
    BeforeEach {
        $password = ConvertTo-SecureString 'synthetic-password' -AsPlainText -Force
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            [pscustomobject]@{
                Config = [pscustomobject]@{
                    urlPost = 'https://login.microsoftonline.com/common/login'
                }
            }
        }
        Mock Connect-M365AuthArtifactSet -ModuleName M365Internals { 'synthetic portal connection' }
    }

    AfterEach {
        $password.Dispose()
    }

    It 'hands off an authenticated terminal response without an Entra page state' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'synthetic-ests', '/', 'login.microsoftonline.com'))
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSUSERLIST', 'synthetic-unrelated-metadata-longer-than-the-auth-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 200; Content = '<html>fixture</html>' }
        }

        Connect-M365Portal -Username 'fixture@example.test' -Password $password -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' |
            Should -Be 'synthetic portal connection'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri -eq 'https://login.microsoftonline.com/common/login' -and $Method -eq 'Post' -and $Body.passwd -eq 'synthetic-password'
        }
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $AuthFlow -eq 'Credential' -and $TenantId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -and
            $EstsAuthCookieValue -eq 'synthetic-ests'
        }
    }

    It 'rejects a terminal response containing only metadata' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSUSERLIST', 'synthetic-unrelated-metadata', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 200; Content = '<html>fixture</html>' }
        }

        { Connect-M365Portal -Username 'fixture@example.test' -Password $password } |
            Should -Throw '*Unexpected response after credential submission*'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 0
    }

    It 'rejects a failed terminal response even when an auth cookie is present' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'synthetic-ests', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 403; Content = '<html>fixture</html>' }
        }

        { Connect-M365Portal -Username 'fixture@example.test' -Password $password } |
            Should -Throw '*Unexpected response after credential submission*'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 0
    }

    It 'rejects an unchanged auth cookie from the pre-sign-in bootstrap' {
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'synthetic-previous-ests', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ Config = [pscustomobject]@{ urlPost = 'https://login.microsoftonline.com/common/login' } }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals {
            [pscustomobject]@{ StatusCode = 200; Content = '<html>fixture</html>' }
        }

        { Connect-M365Portal -Username 'fixture@example.test' -Password $password } |
            Should -Throw '*Unexpected response after credential submission*'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 0
    }
}
