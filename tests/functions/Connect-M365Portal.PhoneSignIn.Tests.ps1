Describe 'Connect-M365Portal passwordless phone sign-in' {
    BeforeEach {
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            [pscustomobject]@{
                LoginUrl = 'https://login.microsoftonline.com/common/authorize'
                Response = [pscustomobject]@{ InputFields = @() }
                Config   = [pscustomobject]@{
                    sFT                  = 'initial-flow'
                    urlGetOneTimeCode    = 'https://login.microsoftonline.com/common/GetOneTimeCode'
                    urlSessionState      = 'https://login.microsoftonline.com/common/DeviceCodeStatus'
                    urlPost              = 'https://login.microsoftonline.com/common/login'
                    iRemoteNgcPollingType = 2
                }
            }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals { throw 'Unexpected offline request' }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -like '*GetCredentialType' } {
            [pscustomobject]@{
                Credentials = [pscustomobject]@{ RemoteNgcParams = [pscustomobject]@{ SessionIdentifier = 'prior-device-code' } }
            }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -like '*GetOneTimeCode' } {
            [pscustomobject]@{
                RemoteNgcParams = [pscustomobject]@{ SessionIdentifier = 'active-device-code'; Entropy = 46 }
                FlowToken       = 'approved-flow'
            }
        }
        Mock Invoke-M365RedirectCapturingWebRequest -ModuleName M365Internals {
            $Session.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'synthetic-phone-session', '/', 'login.microsoftonline.com'))
            $Session.Cookies.Add([System.Net.Cookie]::new('ESTSUSERLIST', 'synthetic-unrelated-metadata-longer-than-the-auth-cookie', '/', 'login.microsoftonline.com'))
            [pscustomobject]@{ Content = 'fixture' }
        }
        Mock Resolve-M365AuthenticationResponse -ModuleName M365Internals { [pscustomobject]@{ } }
        Mock Connect-M365AuthArtifactSet -ModuleName M365Internals { 'synthetic connected session' }
        Mock Invoke-WebRequest -ModuleName M365Internals { throw 'Unexpected offline web request' }
    }

    It 'displays the number and hands off the session only after the service approves it' {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter {
            ([uri]$Uri).AbsolutePath -like '*DeviceCodeStatus'
        } { [pscustomobject]@{ AuthorizationState = 2 } }

        $output = Connect-M365Portal -PhoneSignIn -Username 'fixture@example.test' -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' 6>&1

        $output | Should -Contain 'synthetic connected session'
        ($output | Out-String) | Should -Match 'Approve in Microsoft Authenticator: 46'
        ($output | Out-String) | Should -Not -Match 'synthetic-phone-session|active-device-code|approved-flow'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            ([uri]$Uri).AbsolutePath -like '*GetOneTimeCode'
        }
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            ([uri]$Uri).AbsolutePath -like '*DeviceCodeStatus' -and (ConvertFrom-Json $Body).DeviceCode -eq 'active-device-code'
        }
        Should -Invoke Invoke-M365RedirectCapturingWebRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Post' -and $Body.psRNGCSLK -eq 'active-device-code' -and $Body.psRNGCEntropy -eq '46' -and $Body.flowToken -eq 'approved-flow'
        }
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $AuthFlow -eq 'PhoneSignIn' -and $TenantId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' -and
            $EstsAuthCookieValue -eq 'synthetic-phone-session'
        }
    }

    It 'does not submit or hand off a denied approval' {
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter {
            ([uri]$Uri).AbsolutePath -like '*DeviceCodeStatus'
        } { [pscustomobject]@{ AuthorizationState = 1 } }

        { Connect-M365Portal -PhoneSignIn -Username 'fixture@example.test' 6>$null } |
            Should -Throw '*Phone sign-in was denied*'
        Should -Invoke Invoke-M365RedirectCapturingWebRequest -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Times 0 -Exactly
    }
}
