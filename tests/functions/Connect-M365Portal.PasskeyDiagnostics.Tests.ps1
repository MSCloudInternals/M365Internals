Describe 'Connect-M365Portal standalone passkey submission' {
    BeforeAll {
        $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve+NamedCurves]::nistP256)
        try {
            $descriptorJson = @{
                username     = 'synthetic-user@example.test'
                userHandle   = 'ZmFrZQ'
                credentialId = 'c2VjdXJl'
                privateKey   = $key.ExportPkcs8PrivateKeyPem()
            } | ConvertTo-Json
        }
        finally {
            $key.Dispose()
        }
    }

    BeforeEach {
        $descriptorPath = Join-Path $TestDrive "$([guid]::NewGuid()).json"
        $descriptorJson | Set-Content -LiteralPath $descriptorPath
        $sidecarPath = "$descriptorPath.browser-counter"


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
            Description = 'escaped newlines and colon in JSON error text'
            Content = '{"error_description":"synthetic-private-response\nAADSTS53003\u003a synthetic-private-suffix"}'
            HttpError = $false
            Code = '53003'
        }
        @{
            Description = 'escaped colon and a valid surrogate pair in ESTS HTML config'
            Content = '<script>$Config = {"sErrTxt":"synthetic-private-response\ud83d\ude00\r\nAADSTS50074\u003A synthetic-private-suffix"};</script>'
            HttpError = $false
            Code = '50074'
        }
        @{
            Description = 'an escaped digit in a structured code'
            Content = '{"sErrorCode":"\u00350074"}'
            HttpError = $false
            Code = '50074'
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
        $failure.Exception.Message | Should -BeExactly 'Passkey assertion submission completed without returning an ESTSAUTHPERSISTENT cookie.'
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'retains only the missing-cookie error for <Description>' -ForEach @(
        @{
            Description = 'malformed JSON containing private response text'
            Content = '{"sErrorCode":synthetic-private-response}'
        }
        @{
            Description = 'malformed HTML config containing private response text'
            Content = '<script>$Config = {"sErrorCode":synthetic-private-response};</script>'
        }
        @{
            Description = 'truncated HTML config'
            Content = '<script>$Config = {"sErrorCode":50074,"sErrTxt":"synthetic-private-response"'
        }
        @{
            Description = 'a leading-zero JSON number'
            Content = '{"sErrorCode":050074,"sErrTxt":"synthetic-private-response"}'
        }
        @{
            Description = 'a hexadecimal number in HTML config'
            Content = '<script>$Config = {"sErrorCode":0xBAD1,"sErrTxt":"synthetic-private-response"};</script>'
        }
        @{
            Description = 'a JSON string with an unpaired surrogate'
            Content = '{"sErrorCode":"\uD800","sErrTxt":"synthetic-private-response"}'
        }
        @{
            Description = 'an escaped leading zero in a structured code'
            Content = '{"sErrorCode":"\u003050074","sErrTxt":"synthetic-private-response"}'
        }
        @{
            Description = 'a marker in error text with an unpaired surrogate'
            Content = '{"sErrTxt":"\uDC00 AADSTS50074: synthetic-private-response"}'
        }
        @{
            Description = 'a literal Unicode escape after an escaped backslash'
            Content = '{"sErrTxt":"AADSTS50074\\u003a synthetic-private-response"}'
        }
        @{
            Description = 'exponent notation in a valid JSON number'
            Content = '{"error_codes":[50074e0],"sErrTxt":"synthetic-private-response"}'
        }
    ) {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            @{ Content = $Content }
        }

        $priorErrors = @($Error)
        $failure = $null
        try {
            Connect-M365Portal -Passkey -KeyFilePath $descriptorPath
        }
        catch {
            $failure = $_
        }
        $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })

        $expected = 'Passkey assertion submission completed without returning an ESTSAUTHPERSISTENT cookie.'
        $failure.Exception.Message | Should -BeExactly $expected
        $newErrors.Count | Should -Be 1
        $newErrors[0].Exception.Message | Should -BeExactly $expected
        $newErrors[0].TargetObject | Should -BeExactly $expected
        $newErrors[0].ErrorDetails | Should -BeNullOrEmpty
        $newErrors[0].Exception.InnerException | Should -BeNullOrEmpty
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'preserves the sanitized HTTP failure when no code is recognized' {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::BadRequest)
            throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-http-message', $response)
        }

        $failure = { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw -PassThru
        $failure.Exception.Message | Should -BeExactly 'Passkey assertion submission failed (HTTP 400).'
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'reserves above the browser count before submitting and retains the reservation after rejection' {
        $record = $descriptorJson | ConvertFrom-Json
        $record | Add-Member -NotePropertyName signCount -NotePropertyValue 9
        $record | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath
        $originalHash = (Get-FileHash -LiteralPath $descriptorPath).Hash
        [System.IO.File]::WriteAllText($sidecarPath, "15`n")

        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $wire = ($Body.assertion | ConvertFrom-Json).authenticatorData.Replace('-', '+').Replace('_', '/')
            $authenticatorData = [Convert]::FromBase64String($wire.PadRight(4 * [int][Math]::Ceiling($wire.Length / 4), '='))
            $authenticatorData[33..36] | Should -Be @(0, 0, 0, $expectedCount)
            [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "$expectedCount`n"
            if (-not $reject) {
                $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'synthetic-cookie', '/', 'login.microsoftonline.com'))
            }
            @{ Content = '<form action="https://admin.cloud.microsoft/"></form>' }
        }

        $expectedCount = 16
        $reject = $true
        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw '*without returning an ESTSAUTHPERSISTENT cookie*'
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "16`n"
        if (-not $IsWindows) {
            $privateMode = [System.IO.UnixFileMode]'UserRead, UserWrite'
            [System.IO.File]::GetUnixFileMode($sidecarPath) | Should -Be $privateMode
            [System.IO.File]::GetUnixFileMode("$sidecarPath.lock") | Should -Be $privateMode
        }

        $expectedCount = 17
        $reject = $false
        Connect-M365Portal -Passkey -KeyFilePath $descriptorPath | Should -BeExactly 'synthetic portal connection'
        (Get-FileHash -LiteralPath $descriptorPath).Hash | Should -BeExactly $originalHash
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'seeds the sidecar from the highest credential alias and supports the full wire counter range' {
        $record = $descriptorJson | ConvertFrom-Json
        $record | Add-Member -NotePropertyName signatureCounter -NotePropertyValue 1
        $record | Add-Member -NotePropertyName signCount -NotePropertyValue 4294967294L
        $record | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath

        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $wire = ($Body.assertion | ConvertFrom-Json).authenticatorData.Replace('-', '+').Replace('_', '/')
            $authenticatorData = [Convert]::FromBase64String($wire.PadRight(4 * [int][Math]::Ceiling($wire.Length / 4), '='))
            $authenticatorData[33..36] | Should -Be @(255, 255, 255, 255)
            @{ Content = '' }
        }

        $drivePath = Join-Path 'TestDrive:' (Split-Path -Leaf $descriptorPath)
        { Connect-M365Portal -Passkey -KeyFilePath $drivePath } | Should -Throw '*without returning an ESTSAUTHPERSISTENT cookie*'
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "4294967295`n"
        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw 'The local passkey signature counter is exhausted.'
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'rejects <Description> without advancing or submitting' -ForEach @(
        @{ Description = 'nondecimal sidecar content'; Sidecar = '0xBAD1'; ExpectedSuffix = 'is malformed or out of range.' }
        @{ Description = 'private marker in sidecar content'; Sidecar = 'synthetic-counter-material'; ExpectedSuffix = 'is malformed or out of range.' }
        @{ Description = 'overflowed sidecar content'; Sidecar = '4294967296'; ExpectedSuffix = 'is malformed or out of range.' }
        @{ Description = 'exhausted sidecar content'; Sidecar = '4294967295'; ExpectedSuffix = 'is exhausted.' }
        @{ Description = 'a directory at the sidecar path'; ExpectedSuffix = 'could not be read.' }
    ) {
        if ($null -eq $Sidecar) {
            $null = New-Item -ItemType Directory -Path $sidecarPath
        }
        else {
            [System.IO.File]::WriteAllText($sidecarPath, $Sidecar)
        }
        $priorErrors = @($Error)
        $captured = @()
        try {
            Connect-M365Portal -Passkey -KeyFilePath $descriptorPath -ErrorVariable captured
        }
        catch {
            $failure = $_
        }
        $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })
        $expected = "The local passkey signature counter $ExpectedSuffix"
        $failure.Exception.Message | Should -BeExactly $expected
        $newErrors.Count | Should -Be 1
        foreach ($record in @($newErrors) + @($captured)) {
            $record.Exception.Message | Should -BeExactly $expected
            $record.Exception.InnerException | Should -BeNullOrEmpty
        }
        if ($null -ne $Sidecar) {
            [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly $Sidecar
        }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'rejects a credential counter written as <CounterToken>' -ForEach @(
        @{ CounterToken = '1.5'; Expected = 'The local passkey signature counter is malformed or out of range.' }
        @{ CounterToken = '4294967296'; Expected = 'The local passkey signature counter is malformed or out of range.' }
        @{ CounterToken = '050074'; Expected = 'The local passkey signature counter requires valid JSON.' }
        @{ CounterToken = '0xBAD1'; Expected = 'The local passkey signature counter requires valid JSON.' }
    ) {
        $record = $descriptorJson | ConvertFrom-Json
        $record | Add-Member -NotePropertyName signCount -NotePropertyValue 'syntheticCounterToken'
        ($record | ConvertTo-Json).Replace('"syntheticCounterToken"', $CounterToken) | Set-Content -LiteralPath $descriptorPath
        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw $Expected
        $sidecarPath | Should -Not -Exist
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'fails cleanly if another reader holds the counter lock' {
        [System.IO.File]::WriteAllText($sidecarPath, "15`n")
        $held = [System.IO.FileStream]::new("$sidecarPath.lock", 'CreateNew', 'Write', 'None')
        try {
            $priorErrors = @($Error)
            $captured = @()
            try {
                Connect-M365Portal -Passkey -KeyFilePath $descriptorPath -ErrorVariable captured
            }
            catch {
                $failure = $_
            }
            $expected = 'The local passkey signature counter lock is unavailable.'
            $failure.Exception.Message | Should -BeExactly $expected
            $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })
            $newErrors.Count | Should -Be 1
            $captured.Count | Should -BeGreaterThan 0
            foreach ($record in @($newErrors) + @($captured)) {
                $record.Exception.Message | Should -BeExactly $expected
                $record.TargetObject | Should -BeExactly $expected
                $record.ErrorDetails | Should -BeNullOrEmpty
                $record.Exception.InnerException | Should -BeNullOrEmpty
            }
            [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "15`n"
            Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
        }
        finally {
            $held.Dispose()
        }
    }

    It 'preserves the old count if the replacement cannot be written' -Skip:($IsWindows -or [Environment]::UserName -eq 'root') {
        $folder = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'read-only-counter-directory')
        $descriptorPath = Join-Path $folder.FullName 'synthetic.json'
        $descriptorJson | Set-Content -LiteralPath $descriptorPath
        $sidecarPath = "$descriptorPath.browser-counter"
        [System.IO.File]::WriteAllText($sidecarPath, "15`n")
        [System.IO.File]::WriteAllText("$sidecarPath.lock", '')
        [System.IO.File]::SetUnixFileMode("$sidecarPath.lock", [System.IO.UnixFileMode]'UserRead, UserWrite')
        $mode = [System.IO.File]::GetUnixFileMode($folder.FullName)
        [System.IO.File]::SetUnixFileMode($folder.FullName, [System.IO.UnixFileMode]'UserRead, UserExecute')
        try {
            $priorErrors = @($Error)
            $captured = @()
            try {
                Connect-M365Portal -Passkey -KeyFilePath $descriptorPath -ErrorVariable captured
            }
            catch {
                $failure = $_
            }
            $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })
            $failure.Exception.Message | Should -BeExactly 'The local passkey signature counter could not be saved.'
            $newErrors.Count | Should -Be 1
            foreach ($record in @($newErrors) + @($captured)) {
                $record.Exception.Message | Should -BeExactly 'The local passkey signature counter could not be saved.'
                $record.Exception.InnerException | Should -BeNullOrEmpty
            }
            [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "15`n"
            @(Get-ChildItem -LiteralPath $folder.FullName -Filter '*.tmp').Count | Should -Be 0
            Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
        }
        finally {
            [System.IO.File]::SetUnixFileMode($folder.FullName, $mode)
        }
    }

    It 'rejects a descriptor alias before it could reserve the same count in a second sidecar' -Skip:$IsWindows {
        $record = $descriptorJson | ConvertFrom-Json
        $record | Add-Member -NotePropertyName signCount -NotePropertyValue 15
        $record | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath

        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            @{ Content = '' }
        }
        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw '*without returning an ESTSAUTHPERSISTENT cookie*'
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "16`n"
        $descriptorHash = (Get-FileHash -LiteralPath $descriptorPath).Hash
        $lockInfo = Get-Item -LiteralPath "$sidecarPath.lock"

        # Without the leaf check, this alias has no sidecar and would reserve 16 again from signCount.
        $aliasPath = Join-Path $TestDrive 'synthetic-secret-bearing-alias.json'
        $null = [System.IO.File]::CreateSymbolicLink($aliasPath, $descriptorPath)
        Mock Get-Content -ModuleName M365Internals -ParameterFilter { $LiteralPath -like '*synthetic-secret-bearing-alias.json' } {
            throw 'Unexpected read of the descriptor alias'
        }
        $priorErrors = @($Error)
        $captured = @()
        try {
            Connect-M365Portal -Passkey -KeyFilePath $aliasPath -ErrorVariable captured
        }
        catch {
            $failure = $_
        }

        $expected = 'The passkey file cannot be a link or reparse point.'
        $failure.Exception.Message | Should -BeExactly $expected
        $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })
        $newErrors.Count | Should -Be 1
        $captured.Count | Should -BeGreaterThan 0
        foreach ($errorRecord in @($newErrors) + @($captured)) {
            $errorRecord.Exception.Message | Should -BeExactly $expected
            $errorRecord.TargetObject | Should -BeExactly $expected
            $errorRecord.Exception.InnerException | Should -BeNullOrEmpty
            $errorRecord.ErrorDetails | Should -BeNullOrEmpty
        }
        $aliasInfo = [System.IO.FileInfo]::new($aliasPath)
        $aliasInfo.LinkTarget | Should -BeExactly $descriptorPath
        "$aliasPath.browser-counter" | Should -Not -Exist
        "$aliasPath.browser-counter.lock" | Should -Not -Exist
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "16`n"
        (Get-FileHash -LiteralPath $descriptorPath).Hash | Should -BeExactly $descriptorHash
        (Get-Item -LiteralPath "$sidecarPath.lock").LastWriteTimeUtc | Should -Be $lockInfo.LastWriteTimeUtc
        Should -Invoke Get-Content -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { $LiteralPath -like '*synthetic-secret-bearing-alias.json' }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'rejects a dangling descriptor link without revealing or creating its target' -Skip:$IsWindows {
        $aliasPath = Join-Path $TestDrive 'synthetic-dangling-key.json'
        $targetPath = Join-Path $TestDrive 'synthetic-missing-target.json'
        $null = [System.IO.File]::CreateSymbolicLink($aliasPath, $targetPath)

        $priorErrors = @($Error)
        $captured = @()
        try {
            Connect-M365Portal -Passkey -KeyFilePath $aliasPath -ErrorVariable captured
        }
        catch {
            $failure = $_
        }
        $expected = 'The passkey file cannot be a link or reparse point.'
        $failure.Exception.Message | Should -BeExactly $expected
        $newErrors = @($Error | Where-Object { $_ -notin $priorErrors })
        $newErrors.Count | Should -Be 1
        $captured.Count | Should -BeGreaterThan 0
        foreach ($errorRecord in @($newErrors) + @($captured)) {
            $errorRecord.Exception.Message | Should -BeExactly $expected
            $errorRecord.TargetObject | Should -BeExactly $expected
            $errorRecord.Exception.InnerException | Should -BeNullOrEmpty
            $errorRecord.ErrorDetails | Should -BeNullOrEmpty
        }
        ([System.IO.FileInfo]::new($aliasPath)).LinkTarget | Should -BeExactly $targetPath
        $targetPath | Should -Not -Exist
        "$aliasPath.browser-counter" | Should -Not -Exist
        "$aliasPath.browser-counter.lock" | Should -Not -Exist
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'rejects <Description> without touching the link or target' -Skip:$IsWindows -ForEach @(
        @{ Description = 'a linked sidecar'; LinkIsLock = $false; Dangling = $false }
        @{ Description = 'a dangling sidecar'; LinkIsLock = $false; Dangling = $true; PositiveBaseline = $true }
        @{ Description = 'a linked sidecar with a positive credential counter'; LinkIsLock = $false; Dangling = $false; PositiveBaseline = $true }
        @{ Description = 'a linked lock'; LinkIsLock = $true; Dangling = $false }
        @{ Description = 'a dangling lock'; LinkIsLock = $true; Dangling = $true }
    ) {
        if ($PositiveBaseline) {
            $record = $descriptorJson | ConvertFrom-Json
            $record | Add-Member -NotePropertyName signCount -NotePropertyValue 30
            $record | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath
        }
        $target = Join-Path $TestDrive "$([guid]::NewGuid()).synthetic-link-target"
        if (-not $Dangling) {
            [System.IO.File]::WriteAllText($target, "75`n")
        }
        if ($LinkIsLock) {
            [System.IO.File]::WriteAllText($sidecarPath, "15`n")
            $link = "$sidecarPath.lock"
            $expected = 'The local passkey signature counter lock cannot be a link or reparse point.'
        }
        else {
            $link = $sidecarPath
            $expected = 'The local passkey signature counter cannot be a link or reparse point.'
        }
        $null = [System.IO.File]::CreateSymbolicLink($link, $target)

        $priorErrors = @($Error)
        $captured = @()
        try {
            Connect-M365Portal -Passkey -KeyFilePath $descriptorPath -ErrorVariable captured
        }
        catch {
            $failure = $_
        }
        $failure.Exception.Message | Should -BeExactly $expected
        foreach ($record in @($Error | Where-Object { $_ -notin $priorErrors }) + @($captured)) {
            $record.Exception.Message | Should -BeExactly $expected
            $record.Exception.InnerException | Should -BeNullOrEmpty
        }
        ([System.IO.FileInfo]::new($link)).LinkTarget | Should -BeExactly $target
        if ($Dangling) {
            $target | Should -Not -Exist
        }
        else {
            [System.IO.File]::ReadAllText($target) | Should -BeExactly "75`n"
        }
        if ($LinkIsLock) {
            [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "15`n"
        }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' }
    }

    It 'refuses an existing Unix lock accessible to other users without changing it' -Skip:$IsWindows {
        [System.IO.File]::WriteAllText($sidecarPath, "15`n")
        $lockPath = "$sidecarPath.lock"
        [System.IO.File]::WriteAllText($lockPath, 'synthetic-existing-lock')
        $permissive = [System.IO.UnixFileMode]'UserRead, UserWrite, GroupRead, OtherRead'
        [System.IO.File]::SetUnixFileMode($lockPath, $permissive)

        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw 'The local passkey signature counter lock must be accessible only to its owner.'
        [System.IO.File]::GetUnixFileMode($lockPath) | Should -Be $permissive
        [System.IO.File]::ReadAllText($lockPath) | Should -BeExactly 'synthetic-existing-lock'
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly "15`n"
    }

    It 'reports a <Description> descriptor without retaining its path' -ForEach @(
        @{ Description = 'missing'; Expected = 'The passkey file could not be resolved.' }
        @{ Description = 'unreadable'; Expected = 'The passkey file could not be read.' }
    ) {
        $missingPath = Join-Path $TestDrive 'synthetic-secret-bearing-path.json'
        if ($Description -eq 'unreadable') {
            $null = New-Item -ItemType Directory -Path $missingPath
        }
        $priorErrors = @($Error)
        $captured = @()
        try {
            Connect-M365Portal -Passkey -KeyFilePath $missingPath -ErrorVariable captured
        }
        catch {
            $failure = $_
        }
        $failure.Exception.Message | Should -BeExactly $expected
        foreach ($record in @($Error | Where-Object { $_ -notin $priorErrors }) + @($captured)) {
            $record.Exception.Message | Should -BeExactly $expected
            $record.Exception.InnerException | Should -BeNullOrEmpty
        }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'hands off a counterless local assertion without creating a sidecar or lock' {
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $wire = ($Body.assertion | ConvertFrom-Json).authenticatorData.Replace('-', '+').Replace('_', '/')
            $authenticatorData = [Convert]::FromBase64String($wire.PadRight(4 * [int][Math]::Ceiling($wire.Length / 4), '='))
            $authenticatorData[33..36] | Should -Be @(0, 0, 0, 0)
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'synthetic-cookie', '/', 'login.microsoftonline.com'))
            @{ Content = '<form action="https://admin.cloud.microsoft/"><input type="hidden" name="code" value="synthetic-code"></form>' }
        }

        $priorErrors = @($Error)
        $captured = @()
        Connect-M365Portal -Passkey -KeyFilePath $descriptorPath -ErrorVariable captured | Should -BeExactly 'synthetic portal connection'
        @($Error | Where-Object { $_ -notin $priorErrors }).Count | Should -Be 0
        $captured | Should -BeNullOrEmpty
        $sidecarPath | Should -Not -Exist
        "$sidecarPath.lock" | Should -Not -Exist
        Should -Invoke Complete-M365AdminPortalSignIn -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $InitialFormAction -eq 'https://admin.cloud.microsoft/' -and $InitialHiddenFields.code -eq 'synthetic-code'
        }
    }
}
