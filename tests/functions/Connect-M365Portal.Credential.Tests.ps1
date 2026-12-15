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

    It 'rejects an older shorter cookie if the longer bootstrap cookie disappears' {
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'older-shorter-cookie', '/', 'login.microsoftonline.com'))
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'older-much-longer-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ Config = [pscustomobject]@{ urlPost = 'https://login.microsoftonline.com/common/login' } }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $expired = [System.Net.Cookie]::new('ESTSAUTHPERSISTENT', '', '/', 'login.microsoftonline.com')
            $expired.Expired = $true
            $WebSession.Cookies.Add($expired)
            [pscustomobject]@{ StatusCode = 200; Content = '<html>fixture</html>' }
        }

        { Connect-M365Portal -Username 'fixture@example.test' -Password $password } |
            Should -Throw '*Unexpected response after credential submission*'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 0
    }

    It 'uses a fresh cookie even if an older longer cookie is still present' {
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'older-much-longer-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ Config = [pscustomobject]@{ urlPost = 'https://login.microsoftonline.com/common/login' } }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'fresh-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 200; Content = '<html>fixture</html>' }
        }

        Connect-M365Portal -Username 'fixture@example.test' -Password $password |
            Should -Be 'synthetic portal connection'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $EstsAuthCookieValue -eq 'fresh-cookie' -and
            -not $EstsWebSession.Cookies.GetCookies('https://login.microsoftonline.com/')['ESTSAUTHPERSISTENT']
        }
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
