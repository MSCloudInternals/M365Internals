InModuleScope M365Internals {
    Describe 'Unified connection arguments' {
        BeforeEach {
            Mock Invoke-WebRequest { throw 'Unexpected request' }
            Mock Invoke-RestMethod { throw 'Unexpected request' }
            Mock Invoke-M365BrowserAuthentication { @{ PortalWebSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new() } }
            Mock Invoke-M365CredentialAuthentication { 'fixture' }
            Mock Invoke-M365PhoneSignInAuthentication { 'fixture' }
            Mock Invoke-M365TemporaryAccessPassAuthentication { 'fixture' }
            Mock Resolve-M365TenantIdFromUsername { 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
            Mock Connect-M365AuthArtifactSet { $AuthFlow }
            Mock Get-Credential { [pscredential]::new('admin@example.test', [securestring]::new()) }
            Mock Read-Host { if ($AsSecureString) { [securestring]::new() } else { 'admin@example.test' } }
        }

        It 'exposes Browser by name and keeps the original default and alias' {
            (Get-Command Connect-M365Portal).Parameters['Browser'].Aliases | Should -Contain 'BrowserSignIn'
            Connect-M365Portal | Should -Be BrowserSignIn
            Connect-M365Portal -BrowserSignIn | Should -Be BrowserSignIn
            Connect-M365Portal -Browser -Username admin@example.test -PrivateSession -TimeoutSeconds 90 | Should -Be BrowserSignIn
            Should -Invoke Invoke-M365BrowserAuthentication -Exactly -Times 3
            Should -Invoke Invoke-M365BrowserAuthentication -Exactly -Times 1 -ParameterFilter {
                $PrivateSession -and $TimeoutSeconds -eq 90 -and $Username -eq 'admin@example.test'
            }
        }

        It 'keeps the SSO helper default timeout and profile controls through both entry points' {
            $helper = Get-Command Invoke-M365SsoAuthentication
            ($helper.ScriptBlock.Ast.Body.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'TimeoutSeconds' }).DefaultValue.Value | Should -Be 180
            Mock Invoke-M365SsoAuthentication { @{ PortalWebSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new() } }
            Connect-M365Portal -SSO -Visible -PrivateSession | Should -Be SSO
            Connect-M365PortalBySSO -Visible -PrivateSession | Should -Be SSO
            Should -Invoke Invoke-M365SsoAuthentication -Exactly -Times 2 -ParameterFilter {
                $Visible -and $PrivateSession -and -not $PSBoundParameters.ContainsKey('TimeoutSeconds')
            }
        }

        It 'rejects incompatible options before starting authentication' {
            { Connect-M365Portal -Browser -Passkey -KeyFilePath fixture } | Should -Throw
            { Connect-M365Portal -ResetWebSession -SkipValidation } | Should -Throw
            { Connect-M365Portal -PromptForCredential -Password ([securestring]::new()) } | Should -Throw
            { Connect-M365Portal -EstsCookie -EstsAuthCookieValue fixture -SecureEstsAuthCookieValue ([securestring]::new()) } | Should -Throw
            Should -Invoke Get-Credential -Times 0
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0
            Should -Invoke Connect-M365AuthArtifactSet -Times 0
        }

        It 'prompts in the unified credential flow and preserves MFA settings' {
            Connect-M365Portal -PromptForCredential -MfaMethod PhoneAppOTP -TotpSecret fixture -TimeoutSeconds 320 -SkipValidation | Should -Be Credential
            Should -Invoke Get-Credential -Exactly -Times 1
            Should -Invoke Invoke-M365CredentialAuthentication -Exactly -Times 1 -ParameterFilter {
                $Username -eq 'admin@example.test' -and $Password -is [securestring] -and
                $MfaMethod -eq 'PhoneAppOTP' -and $TotpSecret -eq 'fixture' -and $TimeoutSeconds -eq 320
            }
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 1 -ParameterFilter { $SkipValidation }
        }

        It 'stops on credential cancellation' {
            Mock Get-Credential { $null }
            { Connect-M365PortalByCredential } | Should -Throw '*No credentials provided*'
            Should -Invoke Invoke-M365CredentialAuthentication -Times 0
        }

        It 'uses the same credential path for partial and explicit credentials' {
            Connect-M365PortalByCredential -Username admin@example.test | Should -Be Credential
            Connect-M365Portal -Password ([securestring]::new()) | Should -Be Credential
            Connect-M365Portal -Username admin@example.test -Password ([securestring]::new()) | Should -Be Credential
            Should -Invoke Read-Host -Exactly -Times 2
            Should -Invoke Invoke-M365CredentialAuthentication -Exactly -Times 3 -ParameterFilter {
                $Username -eq 'admin@example.test' -and $Password -is [securestring]
            }
        }

        It 'prompts for phone and TAP inputs and resolves the TAP tenant only when omitted' {
            Connect-M365PortalByPhoneSignIn -TimeoutSeconds 90 | Should -Be PhoneSignIn
            Should -Invoke Invoke-M365PhoneSignInAuthentication -Exactly -Times 1 -ParameterFilter {
                $Username -eq 'admin@example.test' -and $TimeoutSeconds -eq 90
            }
            Connect-M365PortalByTemporaryAccessPass | Should -Be TemporaryAccessPass
            Connect-M365Portal -TAP ([securestring]::new()) -Username admin@example.test -TenantId 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' | Should -Be TemporaryAccessPass
            Should -Invoke Resolve-M365TenantIdFromUsername -Exactly -Times 1
            Should -Invoke Invoke-M365TemporaryAccessPassAuthentication -Exactly -Times 2 -ParameterFilter {
                $Username -eq 'admin@example.test' -and $TemporaryAccessPass -is [securestring] -and
                $TenantId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
            }
        }

        It 'binds plain and secure ESTS values per record with or without an explicit selector' {
            $secure = ConvertTo-SecureString 'secure-fixture' -AsPlainText -Force
            'plain-fixture', $secure | Connect-M365Portal -EstsCookie | Should -HaveCount 2
            $secure, 'plain-fixture' | Connect-M365Portal | Should -HaveCount 2
            'plain-fixture', $secure, 'plain-fixture' | Connect-M365PortalByEstsCookie | Should -HaveCount 3
            Connect-M365Portal -ESTS -SecureEstsAuthCookieValue $secure | Should -Be EstsCookie
            Connect-M365Portal -EstsCookie -EstsAuthCookieValue 'plain-fixture' | Should -Be EstsCookie
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 5 -ParameterFilter { $EstsAuthCookieValue -eq 'plain-fixture' }
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 4 -ParameterFilter { $EstsAuthCookieValue -eq 'secure-fixture' }
            Should -Invoke Invoke-M365BrowserAuthentication -Times 0
        }
    }
}
