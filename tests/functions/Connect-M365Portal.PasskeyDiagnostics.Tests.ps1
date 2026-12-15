Describe 'Connect-M365Portal standalone passkey submission' {
    BeforeAll {
        $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP256)
        try {
            $descriptorPath = Join-Path $TestDrive 'synthetic-passkey.json'
            @{
                username     = 'synthetic-user@example.test'
                userHandle   = 'ZmFrZQ'
                credentialId = 'c2VjdXJl'
                privateKey   = $key.ExportPkcs8PrivateKeyPem()
            } | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath
        }
        finally {
            $key.Dispose()
        }
    }

    BeforeEach {
        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            [pscustomobject]@{
                LoginUrl = 'https://login.microsoftonline.com/common/authorize'
                Config   = [pscustomobject]@{
                    urlGetCredentialType = 'https://login.microsoftonline.com/common/GetCredentialType'
                    urlPost              = 'https://login.microsoftonline.com/common/login'
                    urlCancel            = 'https://login.microsoftonline.com/common/cancel'
                    sFT                  = 'synthetic-bootstrap-token'
                }
            }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals { throw 'Unexpected REST request' }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/GetCredentialType' } { }
        Mock Invoke-WebRequest -ModuleName M365Internals { throw 'Unexpected web request' }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/fido/get' } {
            @{ Content = '<script>$Config = {"sFidoChallenge":"synthetic-challenge","arrFidoAllowList":[],"urlPost":"/common/login","sFT":"synthetic-submit-token"};</script>' }
        }
        Mock Complete-M365AdminPortalSignIn -ModuleName M365Internals {
            [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        }
        Mock Connect-M365AuthArtifactSet -ModuleName M365Internals { 'synthetic portal connection' }
    }

    It 'sanitizes <Description>' -ForEach @(
        @{
            Description = 'structured rejection'
            Content = '{"error_codes":[500121],"error_description":"synthetic-server-text","access_token":"synthetic-response-token"}'
            HttpError = $false
            Code = '500121'
        }
        @{
            Description = 'an ESTS HTML config with a numeric code'
            Content = '<script>$Config = {"sErrorCode":"50074","sErrTxt":"synthetic-server-text"};</script>'
            HttpError = $false
            Code = '50074'
        }
        @{
            Description = 'an AADSTS marker in ESTS error text'
            Content = '<script>$Config = {"strServiceExceptionMessage":"AADSTS53003: synthetic-server-text"};</script>'
            HttpError = $false
            Code = '53003'
        }
        @{
            Description = 'structured rejection on an HTTP error'
            Content = '{"error_codes":[500121],"error_description":"synthetic-server-text"}'
            HttpError = $true
            Code = '500121'
        }
        @{
            Description = 'plain error response with an AADSTS prefix'
            Content = 'AADSTS50074: synthetic-server-text'
            HttpError = $true
            Code = '50074'
        }
    ) {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            if ($HttpError) {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::BadRequest)
                $exception = [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-http-message', $response)
                $record = [System.Management.Automation.ErrorRecord]::new($exception, 'SyntheticHttpError', 'InvalidOperation', $null)
                $record.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Content)
                throw $record
            }
            @{ Content = $Content }
        }

        $failure = { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } |
            Should -Throw -PassThru
        $expectedMessage = "Entra rejected the passkey assertion submission. Service error code: $Code."
        $failure.Exception.Message | Should -BeExactly $expectedMessage
        $failure.Exception.InnerException | Should -BeNullOrEmpty
        $failure.ErrorDetails | Should -BeNullOrEmpty
        $failure.TargetObject | Should -BeExactly $expectedMessage
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'retains the missing-cookie error for <Description>' -ForEach @(
        @{ Description = 'an unrecognized page'; Content = '<p>synthetic-server-text</p>' }
        @{ Description = 'a malformed config'; Content = '<script>$Config = {"sErrorCode":50074' }
        @{ Description = 'a marker in an unrelated field'; Content = '{"flowToken":"AADSTS50074: synthetic-secret"}' }
        @{ Description = 'a malformed error code'; Content = '{"sErrorCode":"50074 synthetic-secret","sErrTxt":"AADSTS50074suffix: synthetic-secret"}' }
    ) {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            @{ Content = $Content }
        }

        $failure = { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw -PassThru
        $failure.Exception.Message | Should -BeExactly 'The ESTS login flow completed without returning an ESTSAUTHPERSISTENT cookie.'
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'preserves the sanitized HTTP failure when no code is recognized' {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::BadRequest)
            throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-http-message', $response)
        }

        $failure = { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw -PassThru
        $failure.Exception.Message | Should -BeExactly 'Microsoft 365 portal sign-in request failed. HTTP 400 (BadRequest).'
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'hands off a successful local assertion session and form' {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'synthetic-cookie', '/', 'login.microsoftonline.com'))
            @{ Content = '<form action="https://admin.cloud.microsoft/"><input type="hidden" name="code" value="synthetic-code"></form>' }
        }

        Connect-M365Portal -Passkey -KeyFilePath $descriptorPath | Should -BeExactly 'synthetic portal connection'
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $InitialFormAction -eq 'https://admin.cloud.microsoft/' -and $InitialHiddenFields.code -eq 'synthetic-code'
        }
    }
}
