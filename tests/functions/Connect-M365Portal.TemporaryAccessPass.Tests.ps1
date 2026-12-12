Describe 'Connect-M365Portal Temporary Access Pass authentication' {
    BeforeEach {
        $tap = ConvertTo-SecureString 'synthetic-pass' -AsPlainText -Force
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
        $tap.Dispose()
    }

    It 'hands off the supported cookie even when larger ESTS metadata is present' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTH', 'synthetic-ests', '/', 'login.microsoftonline.com'))
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSUSERLIST', 'synthetic-unrelated-metadata-longer-than-the-auth-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 200; Content = '' }
        }

        Connect-M365Portal -TemporaryAccessPass $tap -Username 'fixture@example.test' -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' |
            Should -Be 'synthetic portal connection'
        Should -Invoke Get-M365AdminLoginState -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $TenantId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -and $Username -eq 'fixture@example.test'
        }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri -eq 'https://login.microsoftonline.com/common/login' -and $Method -eq 'Post' -and
            $Body -match '(?:^|&)accesspass=synthetic-pass(?:&|$)'
        }
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $AuthFlow -eq 'TemporaryAccessPass' -and $TenantId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -and
            $EstsAuthCookieValue -eq 'synthetic-ests'
        }
    }

    It 'stops if Entra returns only non-authentication cookies' {
        Mock Invoke-WebRequest -ModuleName M365Internals {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSUSERLIST', 'synthetic-unrelated-metadata', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ StatusCode = 200; Content = '' }
        }

        { Connect-M365Portal -TemporaryAccessPass $tap -Username 'fixture@example.test' -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' } |
            Should -Throw '*No ESTS authentication cookie was found*'
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Exactly -Times 0
    }
}
