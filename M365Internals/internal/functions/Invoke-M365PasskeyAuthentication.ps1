function Invoke-M365PasskeyAuthentication {
    <#
    .SYNOPSIS
        Authenticates with a software passkey and returns an authenticated portal session.

    .DESCRIPTION
        Loads a WebAuthn passkey from a JSON credential file, starts the sign-in flow from
        the Microsoft 365 admin portal login bootstrap, completes the native Microsoft Entra
        ID FIDO sign-in sequence over HTTPS, and returns an authenticated web session for
        admin.cloud.microsoft.

        Local passkeys contain a privateKey value directly in the JSON credential file.
        Azure Key Vault-backed passkeys contain a keyVault object that references the signing
        key while keeping the private key material out of the credential file.

    .PARAMETER KeyFilePath
        Path to the passkey JSON file. The file must contain credentialId, userHandle,
        and username properties plus either privateKey or keyVault. relyingParty and url
        default to login.microsoft.com when omitted.

    .PARAMETER KeyVaultTenantId
        Optional Entra tenant ID used when acquiring a Key Vault access token through the
        Az module or Azure CLI.

    .PARAMETER KeyVaultClientId
        Optional client ID of a user-assigned managed identity used when acquiring a Key Vault
        access token from IMDS.

    .PARAMETER KeyVaultApiVersion
        Azure Key Vault REST API version used for the Sign operation. Defaults to 7.4.

    .PARAMETER UserAgent
        User-Agent string used for the authentication flow.

    .EXAMPLE
        Invoke-M365PasskeyAuthentication -KeyFilePath '.\admin.passkey'

        Authenticates with a local software passkey file and returns an authenticated
        web session for the Microsoft 365 admin portal.

    .EXAMPLE
        Invoke-M365PasskeyAuthentication -KeyFilePath '.\admin-kv.passkey' -KeyVaultTenantId '8612f621-73ca-4c12-973c-0da732bc44c2'

        Authenticates with an Azure Key Vault-backed passkey file and returns an authenticated
        web session for the Microsoft 365 admin portal.

    .OUTPUTS
        Microsoft.PowerShell.Commands.WebRequestSession
        Returns an authenticated web session for the Microsoft 365 admin portal.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$KeyFilePath,

        [string]$KeyVaultTenantId,

        [string]$KeyVaultClientId,

        [string]$KeyVaultApiVersion = '7.4',

        [string]$UserAgent = (Get-M365DefaultUserAgent)
    )

    process {
        function ConvertFrom-Base64UrlString {
            param (
                [Parameter(Mandatory)]
                [string]$Value
            )

            $normalized = $Value.Replace('-', '+').Replace('_', '/')
            $paddingLength = (4 - ($normalized.Length % 4)) % 4
            if ($paddingLength -gt 0) {
                $normalized += ('=' * $paddingLength)
            }

            [Convert]::FromBase64String($normalized)
        }

        function ConvertTo-Base64UrlString {
            param (
                [Parameter(Mandatory)]
                [byte[]]$Bytes
            )

            [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
        }

        function ConvertFrom-UuidToBase64UrlString {
            param (
                [Parameter(Mandatory)]
                [string]$Value
            )

            if ($Value -notmatch '(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
                return $Value
            }

            $hexString = $Value.Replace('-', '')
            $rawBytes = [byte[]]::new($hexString.Length / 2)
            for ($index = 0; $index -lt $hexString.Length; $index += 2) {
                $rawBytes[$index / 2] = [Convert]::ToByte($hexString.Substring($index, 2), 16)
            }

            ConvertTo-Base64UrlString -Bytes $rawBytes
        }

        function ConvertTo-PemPrivateKey {
            param (
                [Parameter(Mandatory)]
                [string]$PrivateKey
            )

            if ($PrivateKey.Trim() -match '^-----BEGIN PRIVATE KEY-----') {
                return $PrivateKey
            }

            $cleanKey = $PrivateKey.Trim() -replace "`r|`n|\s", ''
            $cleanKey = $cleanKey -replace '-', '+' -replace '_', '/'
            $paddingLength = (4 - ($cleanKey.Length % 4)) % 4
            if ($paddingLength -gt 0) {
                $cleanKey += ('=' * $paddingLength)
            }

            $wrappedKey = ''
            for ($index = 0; $index -lt $cleanKey.Length; $index += 64) {
                if (($index + 64) -lt $cleanKey.Length) {
                    $wrappedKey += $cleanKey.Substring($index, 64) + "`n"
                }
                else {
                    $wrappedKey += $cleanKey.Substring($index)
                }
            }

            "-----BEGIN PRIVATE KEY-----`n$wrappedKey`n-----END PRIVATE KEY-----"
        }

        function ConvertFrom-IeeeToDerSignature {
            param (
                [Parameter(Mandatory)]
                [byte[]]$IeeeSignature
            )

            if ($IeeeSignature.Length -ne 64) {
                throw "Invalid IEEE P1363 signature length: $($IeeeSignature.Length). Expected 64 bytes for ES256."
            }

            $r = $IeeeSignature[0..31]
            $s = $IeeeSignature[32..63]
            while ($r.Length -gt 1 -and $r[0] -eq 0) {
                $r = $r[1..($r.Length - 1)]
            }
            while ($s.Length -gt 1 -and $s[0] -eq 0) {
                $s = $s[1..($s.Length - 1)]
            }
            if ($r[0] -ge 0x80) {
                $r = @(0) + $r
            }
            if ($s[0] -ge 0x80) {
                $s = @(0) + $s
            }

            [byte[]](@(0x30, ($r.Length + $s.Length + 4), 0x02, $r.Length) + $r + @(0x02, $s.Length) + $s)
        }

        function Get-Sha256Hash {
            param (
                [Parameter(Mandatory)]
                [byte[]]$Bytes
            )

            $sha256 = [System.Security.Cryptography.SHA256]::Create()
            try {
                $sha256.ComputeHash($Bytes)
            }
            finally {
                $sha256.Dispose()
            }
        }

        function Get-HiddenFormFieldMap {
            param (
                [Parameter(Mandatory)]
                [string]$Html
            )

            $fields = @{}
            $inputMatches = [System.Text.RegularExpressions.Regex]::Matches($Html, '<input\b[^>]*>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            foreach ($inputMatch in $inputMatches) {
                $tag = $inputMatch.Value
                if ($tag -notmatch 'type=["'']hidden["'']') {
                    continue
                }

                $nameMatch = [System.Text.RegularExpressions.Regex]::Match($tag, 'name=["''](?<name>[^"'']+)["'']', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                if (-not $nameMatch.Success) {
                    continue
                }

                $valueMatch = [System.Text.RegularExpressions.Regex]::Match($tag, 'value=["''](?<value>[^"'']*)["'']', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                $fieldValue = if ($valueMatch.Success) {
                    [System.Net.WebUtility]::HtmlDecode($valueMatch.Groups['value'].Value)
                }
                else {
                    ''
                }

                $fields[$nameMatch.Groups['name'].Value] = $fieldValue
            }

            $fields
        }

        function Get-FormAction {
            param (
                [Parameter(Mandatory)]
                [string]$Html
            )

            $formMatch = [regex]::Match($Html, '<form\b[^>]*action=["''](?<value>[^"'']+)["'']', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            if (-not $formMatch.Success) {
                return $null
            }

            [System.Net.WebUtility]::HtmlDecode($formMatch.Groups['value'].Value)
        }

        function Get-PasskeyRequestState {
            param (
                [Parameter(Mandatory)]
                [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

                [Parameter(Mandatory)]
                [string]$Agent
            )

            Get-M365AdminLoginState -WebSession $Session -UserAgent $Agent
        }

        function Invoke-GetCredentialTypeRequest {
            param (
                [Parameter(Mandatory)]
                [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

                [Parameter(Mandatory)]
                [pscustomobject]$LoginState,

                [Parameter(Mandatory)]
                [string]$Username,

                [Parameter(Mandatory)]
                [string]$Agent
            )

            $config = $LoginState.Config
            $requestBody = [ordered]@{
                username                       = $Username
                isOtherIdpSupported            = $true
                checkPhones                    = $false
                isRemoteNGCSupported           = $true
                isCookieBannerShown            = $false
                isFidoSupported                = $true
                originalRequest                = $config.sCtx
                country                        = if ($config.country) { $config.country } else { 'US' }
                forceotclogin                  = $false
                isExternalFederationDisallowed = $false
                isRemoteConnectSupported       = $false
                federationFlags                = 0
                isSignup                       = $false
                flowToken                      = $config.sFT
                isAccessPassSupported          = $true
                isQrCodePinSupported           = $true
            } | ConvertTo-Json -Compress

            $requestHeaders = @{
                Accept              = 'application/json'
                Origin              = 'https://login.microsoftonline.com'
                Referer             = $LoginState.LoginUrl
                canary              = $config.apiCanary
                'client-request-id' = ([guid]::NewGuid().Guid)
                hpgact              = [string]$config.hpgact
                hpgid               = [string]$config.hpgid
                hpgrequestid        = ([guid]::NewGuid().Guid)
            }

            $null = Invoke-RestMethod -Debug:$false -Verbose:$false -Method Post -Uri (Resolve-M365EstsUrl -Url $config.urlGetCredentialType) -Headers $requestHeaders -ContentType 'application/json; charset=UTF-8' -Body $requestBody -WebSession $Session -UserAgent $Agent
        }

        function Get-EncodedCredentialList {
            param (
                [Parameter(Mandatory)]
                [string[]]$PasskeyIds
            )

            $encodedValues = foreach ($credentialId in $PasskeyIds) {
                [Convert]::ToBase64String((ConvertFrom-Base64UrlString -Value $credentialId))
            }

            [string]::Join(',', $encodedValues)
        }

        function Get-FidoChallengeState {
            param (
                [Parameter(Mandatory)]
                [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

                [Parameter(Mandatory)]
                [pscustomobject]$LoginState,

                [Parameter(Mandatory)]
                [string[]]$PasskeyIds,

                [Parameter(Mandatory)]
                [string]$Username,

                [Parameter(Mandatory)]
                [string]$Agent
            )

            $config = $LoginState.Config
            $resumeUrl = if ($config.PSObject.Properties['urlResume'] -and $config.urlResume) {
                Resolve-M365EstsUrl -Url $config.urlResume
            }
            else {
                'https://login.microsoftonline.com/common/resume?ctx=' + [uri]::EscapeDataString([string]$config.sCtx)
            }

            $cancelUrl = if ($config.PSObject.Properties['urlLogin'] -and $config.urlLogin) {
                Resolve-M365EstsUrl -Url $config.urlLogin
            }
            else {
                Resolve-M365EstsUrl -Url $config.urlCancel
            }

            $formFields = [ordered]@{
                allowedIdentities             = 2
                canary                        = $config.sFT
                serverChallenge               = $config.sFT
                postBackUrl                   = Resolve-M365EstsUrl -Url $config.urlPost
                postBackUrlAad                = if ($config.PSObject.Properties['urlPostAad']) { Resolve-M365EstsUrl -Url $config.urlPostAad } else { Resolve-M365EstsUrl -Url $config.urlPost }
                cancelUrl                     = $cancelUrl
                resumeUrl                     = $resumeUrl
                correlationId                 = $config.correlationId
                credentialsJson               = Get-EncodedCredentialList -PasskeyIds $PasskeyIds
                ctx                           = $config.sCtx
                username                      = $Username
                hasMsftAuthAppPasskey         = 1
                hasMsftAndroidAuthAppPasskey  = 1
                loginCanary                   = $config.canary
            }

            $fidoResponse = Invoke-WebRequest -Debug:$false -Verbose:$false -Method Post -Uri 'https://login.microsoft.com/common/fido/get?uiflavor=Web' -Body $formFields -ContentType 'application/x-www-form-urlencoded' -WebSession $Session -UserAgent $Agent -Headers @{ Origin = 'https://login.microsoftonline.com'; Referer = 'https://login.microsoftonline.com/' }
            $fidoConfig = Get-M365LoginPageConfig -Content $fidoResponse.Content

            [pscustomobject]@{
                Config   = $fidoConfig
                Response = $fidoResponse
            }
        }

        function ConvertTo-LocalPasskeyCounter {
            param ($Value)

            $count = [uint32]0
            if (($Value -isnot [string] -and $Value -isnot [int] -and $Value -isnot [long]) -or
                [string]$Value -cnotmatch '\A(?:0|[1-9][0-9]{0,9})\z' -or
                -not [uint32]::TryParse([string]$Value, [ref]$count)) {
                throw 'The local passkey signature counter is malformed or out of range.'
            }
            return $count
        }

        function Initialize-LocalPasskeyFileIO {
            if ('M365Internals.LocalPasskeyFileIO' -as [type]) {
                return
            }

            # Catch path-bearing filesystem exceptions before they enter PowerShell's error streams.
            Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Globalization;
using System.IO;

namespace M365Internals
{
    public static class LocalPasskeyFileIO
    {
        public enum Status { Ok, ReadFailed, InvalidCount, Exhausted, LinkedSidecar, LinkedLock, LockUnavailable, LockPermissions, SaveFailed }
        private enum Entry { Missing, File, Link, Invalid }
        private const UnixFileMode PrivateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;

        private static bool IsFileError(Exception error) =>
            error is IOException || error is UnauthorizedAccessException ||
            error is System.Security.SecurityException || error is ArgumentException ||
            error is NotSupportedException;

        // GetAttributes reports reparse points even when their targets are missing.
        private static Entry Inspect(string path)
        {
            try
            {
                var attributes = File.GetAttributes(path);
                if ((attributes & FileAttributes.ReparsePoint) != 0) return Entry.Link;
                return (attributes & FileAttributes.Directory) != 0 ? Entry.Invalid : Entry.File;
            }
            catch (FileNotFoundException) { return Entry.Missing; }
            catch (Exception error) when (IsFileError(error)) { return Entry.Invalid; }
        }

        private static Status ReadCount(string path, out uint count)
        {
            count = 0;
            var entry = Inspect(path);
            if (entry == Entry.Missing) return Status.Ok;
            if (entry == Entry.Link) return Status.LinkedSidecar;
            if (entry != Entry.File) return Status.ReadFailed;

            try
            {
                using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
                entry = Inspect(path);
                if (entry == Entry.Link) return Status.LinkedSidecar;
                // A cooperating writer can have atomically replaced the opened snapshot.
                if (entry != Entry.File) return Status.ReadFailed;
                using var reader = new StreamReader(stream);
                char[] buffer = new char[64];
                int length = reader.ReadBlock(buffer, 0, buffer.Length);
                if (length == buffer.Length) return Status.InvalidCount;
                string text = new string(buffer, 0, length).Trim();
                if (text.Length == 0 || text.Length > 10 || (text.Length > 1 && text[0] == '0'))
                    return Status.InvalidCount;
                foreach (char digit in text)
                    if (digit < '0' || digit > '9') return Status.InvalidCount;
                return uint.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out count)
                    ? Status.Ok : Status.InvalidCount;
            }
            catch (Exception error) when (IsFileError(error)) { return Status.ReadFailed; }
        }

        private static FileStream OpenPrivate(string path, FileMode mode)
        {
            var options = new FileStreamOptions { Mode = mode, Access = FileAccess.Write, Share = FileShare.None };
            if (!OperatingSystem.IsWindows() && mode == FileMode.CreateNew) options.UnixCreateMode = PrivateMode;
            return new FileStream(path, options);
        }

        private static Status SaveCount(string path, uint count)
        {
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            bool created = false;
            try
            {
                using (var stream = OpenPrivate(temp, FileMode.CreateNew))
                {
                    created = true;
                    byte[] bytes = System.Text.Encoding.ASCII.GetBytes(count.ToString(CultureInfo.InvariantCulture) + "\n");
                    stream.Write(bytes);
                    stream.Flush(true);
                }

                var entry = Inspect(path);
                if (entry == Entry.Link) return Status.LinkedSidecar;
                if (entry == Entry.Invalid) return Status.SaveFailed;
                File.Move(temp, path, true);
                created = false;
                return Status.Ok;
            }
            catch (Exception error) when (IsFileError(error)) { return Status.SaveFailed; }
            finally
            {
                if (created)
                {
                    try { File.Delete(temp); }
                    catch (Exception error) when (IsFileError(error)) {}
                }
            }
        }

        public static Status Reserve(string keyPath, uint credentialCount, out uint count, out FileStream lease)
        {
            count = 0;
            lease = null;
            string sidecar = keyPath + ".browser-counter";
            uint observed = 0;
            if (credentialCount == 0)
            {
                var initial = ReadCount(sidecar, out observed);
                if (initial != Status.Ok || observed == 0) return initial;
            }
            else if (Inspect(sidecar) == Entry.Link)
            {
                return Status.LinkedSidecar;
            }

            string lockPath = sidecar + ".lock";
            var entry = Inspect(lockPath);
            if (entry == Entry.Link) return Status.LinkedLock;
            if (entry == Entry.Invalid) return Status.LockUnavailable;

            FileStream locked = null;
            try
            {
                // CreateNew cannot follow a dangling link that appeared after the check.
                locked = OpenPrivate(lockPath, entry == Entry.Missing ? FileMode.CreateNew : FileMode.Open);
                entry = Inspect(lockPath);
                if (entry == Entry.Link) return Status.LinkedLock;
                if (entry != Entry.File) return Status.LockUnavailable;
                if (!OperatingSystem.IsWindows() && (File.GetUnixFileMode(locked.SafeFileHandle) & ~PrivateMode) != 0)
                    return Status.LockPermissions;

                var readStatus = ReadCount(sidecar, out uint stored);
                if (readStatus != Status.Ok) return readStatus;
                uint previous = Math.Max(credentialCount, Math.Max(observed, stored));
                if (previous == uint.MaxValue) return Status.Exhausted;
                count = previous + 1;
                var writeStatus = SaveCount(sidecar, count);
                if (writeStatus != Status.Ok) return writeStatus;
                lease = locked;
                return Status.Ok;
            }
            catch (Exception error) when (IsFileError(error)) { return Status.LockUnavailable; }
            finally { if (lease == null) Release(locked); }
        }

        public static void Release(FileStream lease)
        {
            try { lease?.Dispose(); }
            catch (Exception error) when (IsFileError(error)) {}
        }
    }
}
'@
        }

        function Lock-LocalPasskeyCounter {
            param (
                [string]$KeyPath,
                [uint32]$CredentialCount
            )

            Initialize-LocalPasskeyFileIO
            $count = [uint32]0
            $counterLock = $null
            $status = [M365Internals.LocalPasskeyFileIO]::Reserve($KeyPath, $CredentialCount, [ref]$count, [ref]$counterLock)
            switch ($status.ToString()) {
                'Ok'               { return [pscustomobject]@{ Count = $count; Lock = $counterLock } }
                'LinkedSidecar'    { throw 'The local passkey signature counter cannot be a link or reparse point.' }
                'LinkedLock'       { throw 'The local passkey signature counter lock cannot be a link or reparse point.' }
                'LockPermissions'  { throw 'The local passkey signature counter lock must be accessible only to its owner.' }
                'ReadFailed'       { throw 'The local passkey signature counter could not be read.' }
                'InvalidCount'     { throw 'The local passkey signature counter is malformed or out of range.' }
                'Exhausted'        { throw 'The local passkey signature counter is exhausted.' }
                'SaveFailed'       { throw 'The local passkey signature counter could not be saved.' }
                default            { throw 'The local passkey signature counter lock is unavailable.' }
            }
        }

        function Get-AuthenticatorData {
            param (
                [Parameter(Mandatory)]
                [string]$RpId,

                [uint32]$SignatureCounter = 0
            )

            $rpIdHash = Get-Sha256Hash -Bytes ([System.Text.Encoding]::UTF8.GetBytes($RpId))
            $authenticatorData = [byte[]]::new(37)
            [System.Array]::Copy($rpIdHash, 0, $authenticatorData, 0, $rpIdHash.Length)
            $authenticatorData[32] = 0x05
            $counterBytes = [BitConverter]::GetBytes([uint32]$SignatureCounter)
            if ([BitConverter]::IsLittleEndian) {
                [Array]::Reverse($counterBytes)
            }

            [System.Array]::Copy($counterBytes, 0, $authenticatorData, 33, $counterBytes.Length)
            $authenticatorData
        }

        function ConvertTo-PlainTextString {
            param (
                [Parameter(Mandatory)]
                [System.Security.SecureString]$SecureString
            )

            $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
            try {
                [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
            }
            finally {
                [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }
        }

        function Resolve-KeyVaultKeyReference {
            param (
                [Parameter(Mandatory)]
                [pscustomobject]$KeyVault
            )

            $vaultName = if ($KeyVault.PSObject.Properties['vaultName']) { [string]$KeyVault.vaultName } else { $null }
            $keyName = if ($KeyVault.PSObject.Properties['keyName']) { [string]$KeyVault.keyName } else { $null }
            $keyVersion = if ($KeyVault.PSObject.Properties['keyVersion']) { [string]$KeyVault.keyVersion } else { $null }
            $keyId = if ($KeyVault.PSObject.Properties['keyId']) { [string]$KeyVault.keyId } else { $null }
            $keyUri = $null

            if ($keyId) {
                try {
                    $keyIdUri = [uri]$keyId
                    $keyUri = $keyId
                    if (-not $vaultName) {
                        $vaultName = ($keyIdUri.Host -split '\.')[0]
                    }
                    $pathSegments = $keyIdUri.AbsolutePath.Trim('/') -split '/'
                    if ($pathSegments.Length -ge 2 -and $pathSegments[0] -eq 'keys') {
                        if (-not $keyName) {
                            $keyName = $pathSegments[1]
                        }
                        if (-not $keyVersion -and $pathSegments.Length -ge 3) {
                            $keyVersion = $pathSegments[2]
                        }
                    }
                }
                catch {
                    throw 'The keyVault.keyId value is not a valid URI.'
                }
            }

            if (-not $vaultName -or -not $keyName) {
                throw "The passkey file must include keyVault.vaultName and keyVault.keyName, or a parseable keyVault.keyId value."
            }

            if (-not $keyUri) {
                if ($vaultName -notmatch '\A[a-z0-9][a-z0-9-]*\z' -or $keyName -notmatch '\A[a-z0-9-]+\z' -or
                    ($keyVersion -and $keyVersion -notmatch '\A[a-z0-9-]+\z')) {
                    throw 'The passkey descriptor must use a valid Azure Key Vault key identifier.'
                }
                $keyUri = "https://$vaultName.vault.azure.net/keys/$keyName"
                if ($keyVersion) {
                    $keyUri += "/$keyVersion"
                }
            }

            $signingUri = $null
            if (-not [uri]::TryCreate($keyUri, [UriKind]::Absolute, [ref]$signingUri) -or
                $signingUri.Scheme -ne 'https' -or -not $signingUri.IsDefaultPort -or
                $signingUri.UserInfo -or $signingUri.Query -or $signingUri.Fragment -or
                $signingUri.IdnHost -notmatch '\A[a-z0-9][a-z0-9-]*\.(?:vault|managedhsm)\.(?:azure\.(?:net|cn)|usgovcloudapi\.net)\z' -or
                $signingUri.AbsolutePath -notmatch '\A/keys/[a-z0-9-]+(?:/[a-z0-9-]+)?/?\z') {
                throw 'The passkey descriptor must use a valid Azure Key Vault key identifier.'
            }
            $keyUri = $signingUri.AbsoluteUri.TrimEnd('/')

            [pscustomobject]@{
                vaultName  = $vaultName
                keyName    = $keyName
                keyVersion = $keyVersion
                keyId      = $keyId
                keyUri     = $keyUri
            }
        }

        function Get-KeyVaultAccessToken {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
            param (
                [string]$TenantId,

                [string]$ClientId
            )

            $resource = 'https://vault.azure.net'

            if (Get-Command Get-AzAccessToken -ErrorAction SilentlyContinue) {
                try {
                    $azParams = @{ ResourceUrl = $resource }
                    if ($TenantId) {
                        $azParams.TenantId = $TenantId
                    }

                    $azToken = Get-AzAccessToken -Debug:$false -Verbose:$false @azParams -ErrorAction Stop
                    if ($azToken.Token -is [System.Security.SecureString]) {
                        return ConvertTo-PlainTextString -SecureString $azToken.Token
                    }

                    return [string]$azToken.Token
                }
                catch {
                    Write-Verbose "Az module token acquisition failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                }
            }

            if (Get-Command az -ErrorAction SilentlyContinue) {
                try {
                    $azCliArgs = @('account', 'get-access-token', '--resource', $resource, '--output', 'json')
                    if ($TenantId) {
                        $azCliArgs += @('--tenant', $TenantId)
                    }

                    $azCliOutput = & az @azCliArgs 2>&1
                    if ($LASTEXITCODE -eq 0) {
                        return ((($azCliOutput | Out-String) | ConvertFrom-Json).accessToken)
                    }

                    Write-Verbose "Azure CLI token acquisition failed (exit code $LASTEXITCODE)."
                }
                catch {
                    Write-Verbose "Azure CLI token acquisition failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                }
            }

            try {
                $imdsUri = 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=' + [uri]::EscapeDataString($resource)
                if ($ClientId) {
                    $imdsUri += '&client_id=' + [uri]::EscapeDataString($ClientId)
                }

                return (Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $imdsUri -Headers @{ Metadata = 'true' } -TimeoutSec 3 -ErrorAction Stop).access_token
            }
            catch {
                Write-Verbose "IMDS token acquisition failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
            }

            throw @"
Could not obtain an Azure Key Vault access token. Ensure one of the following:
  * Run Connect-AzAccount before calling this cmdlet
  * Sign in with Azure CLI: az login
  * Run this cmdlet from an Azure resource with a managed identity assigned
  * Provide -KeyVaultClientId for a user-assigned managed identity when using IMDS
"@
        }

        function Get-AssertionPayload {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that builds a WebAuthn assertion payload from in-memory signing material.')]
            param (
                [Parameter(Mandatory)]
                [pscustomobject]$PasskeyCredential,

                [Parameter(Mandatory)]
                [string]$Challenge,

                [uint32]$SignatureCounter = 0,

                [string]$PrivateKeyPem,

                [pscustomobject]$KeyVaultInfo,

                [string]$KeyVaultToken,

                [string]$KeyVaultApiVersion = '7.4'
            )

            $challengeBytes = [System.Text.Encoding]::UTF8.GetBytes($Challenge)
            $clientData = [ordered]@{
                type        = 'webauthn.get'
                challenge   = ConvertTo-Base64UrlString -Bytes $challengeBytes
                origin      = $PasskeyCredential.origin.TrimEnd('/')
                crossOrigin = $false
            } | ConvertTo-Json -Compress

            $clientDataBytes = [System.Text.Encoding]::UTF8.GetBytes($clientData)
            $clientDataHash = Get-Sha256Hash -Bytes $clientDataBytes
            $authenticatorData = Get-AuthenticatorData -RpId $PasskeyCredential.relyingParty -SignatureCounter $SignatureCounter
            $signedBytes = [byte[]]::new($authenticatorData.Length + $clientDataHash.Length)
            [System.Array]::Copy($authenticatorData, 0, $signedBytes, 0, $authenticatorData.Length)
            [System.Array]::Copy($clientDataHash, 0, $signedBytes, $authenticatorData.Length, $clientDataHash.Length)

            $signedHash = Get-Sha256Hash -Bytes $signedBytes
            if ($KeyVaultInfo -and $KeyVaultToken) {
                $signUri = "$($KeyVaultInfo.keyUri)/sign?api-version=$KeyVaultApiVersion"
                $requestHeaders = @{ Authorization = "Bearer $KeyVaultToken"; 'Content-Type' = 'application/json' }
                $requestBody = @{ alg = 'ES256'; value = (ConvertTo-Base64UrlString -Bytes $signedHash) } | ConvertTo-Json -Compress

                $signature = $null
                $retryDelayMilliseconds = 1000
                for ($attempt = 1; $attempt -le 3; $attempt++) {
                    try {
                        $signResult = Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $signUri -Method Post -Headers $requestHeaders -Body $requestBody -MaximumRedirection 0 -ErrorAction Stop
                        if (-not $signResult.value) {
                            throw 'Azure Key Vault returned an empty signature value.'
                        }

                        $signature = ConvertFrom-IeeeToDerSignature -IeeeSignature (ConvertFrom-Base64UrlString -Value $signResult.value)
                        break
                    }
                    catch {
                        if ($attempt -ge 3) {
                            throw "Azure Key Vault signing failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                        }

                        Start-Sleep -Milliseconds $retryDelayMilliseconds
                        $retryDelayMilliseconds *= 2
                    }
                }
            }
            else {
                $ecdsa = [System.Security.Cryptography.ECDsa]::Create()
                try {
                    $ecdsa.ImportFromPem($PrivateKeyPem)
                    try {
                        $signature = $ecdsa.SignHash($signedHash, [System.Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence)
                    }
                    catch {
                        $signature = ConvertFrom-IeeeToDerSignature -IeeeSignature ($ecdsa.SignHash($signedHash))
                    }
                }
                finally {
                    $ecdsa.Dispose()
                }
            }

            [ordered]@{
                id                = $PasskeyCredential.credentialId
                clientDataJSON    = ConvertTo-Base64UrlString -Bytes $clientDataBytes
                authenticatorData = ConvertTo-Base64UrlString -Bytes $authenticatorData
                signature         = ConvertTo-Base64UrlString -Bytes $signature
                userHandle        = if ($PasskeyCredential.userHandle) { $PasskeyCredential.userHandle } else { '' }
            } | ConvertTo-Json -Compress
        }

        function Get-FidoSubmissionJsonString {
            param ([System.Text.Json.JsonElement]$Value)

            if ($Value.ValueKind -ne 'String') {
                return
            }

            # JSON syntax validation accepts unpaired surrogate escapes, but GetString throws on them.
            # Check whole escape sequences so an escaped backslash does not start a Unicode escape.
            if ($Value.GetRawText() -match '\A"(?:[^"\\]|\\(?:["\\/bfnrt]|u(?!d[89a-f])[0-9a-f]{4})|\\ud[89ab][0-9a-f]{2}\\ud[c-f][0-9a-f]{2})*"\z') {
                return $Value.GetString()
            }
        }

        function Get-FidoSubmissionErrorCode {
            param ([string]$Content)

            if ([string]::IsNullOrWhiteSpace($Content)) {
                return
            }

            if ($Content -match '\A\s*AADSTS([1-9][0-9]{3,7}):') {
                return $Matches[1]
            }

            $json = if ($Content.TrimStart().StartsWith('{')) {
                $Content
            }
            elseif ($Content -match '\$Config\s*=\s*\{') {
                Get-M365LoginPageConfig -Content $Content -AsJson
            }

            # Test-Json uses the same strict JSON parser and can discard validation errors
            # before they reach $Error. Read numeric tokens without converting their values.
            if (-not $json -or -not (Test-Json -Json $json -ErrorAction Ignore)) {
                return
            }

            $document = [System.Text.Json.JsonDocument]::Parse($json)
            try {
                $value = [System.Text.Json.JsonElement]::new()
                foreach ($field in 'sErrorCode', 'errorCode', 'error_codes') {
                    if (-not $document.RootElement.TryGetProperty($field, [ref]$value)) {
                        continue
                    }
                    $codes = if ($value.ValueKind -eq 'Array') { $value.EnumerateArray() } else { $value }
                    foreach ($code in $codes) {
                        if ($code.ValueKind -eq 'Number' -and $code.GetRawText() -match '\A([1-9][0-9]{3,7})\z') {
                            return $Matches[1]
                        }
                        if ((Get-FidoSubmissionJsonString -Value $code) -match '\A(?:AADSTS)?([1-9][0-9]{3,7})\z') {
                            return $Matches[1]
                        }
                    }
                }

                foreach ($field in 'strServiceExceptionMessage', 'sErrTxt', 'error_description') {
                    if ($document.RootElement.TryGetProperty($field, [ref]$value) -and
                        (Get-FidoSubmissionJsonString -Value $value) -match '\bAADSTS([1-9][0-9]{3,7}):') {
                        return $Matches[1]
                    }
                }
            }
            finally {
                $document.Dispose()
            }
        }

        function Submit-FidoAssertion {
            param (
                [Parameter(Mandatory)]
                [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

                [Parameter(Mandatory)]
                [pscustomobject]$FidoState,

                [Parameter(Mandatory)]
                [string]$Assertion,

                [Parameter(Mandatory)]
                [string]$Agent
            )

            $config = $FidoState.Config
            $submitCode = $null
            try {
                $submitResponse = Invoke-WebRequest -Debug:$false -Verbose:$false -Method Post -Uri (Resolve-M365EstsUrl -Url $config.urlPost) -Body ([ordered]@{
                    type         = 23
                    ps           = 23
                    assertion    = $Assertion
                    lmcCanary    = $config.sCrossDomainCanary
                    hpgrequestid = ([guid]::NewGuid().Guid)
                    ctx          = $config.sCtx
                    canary       = $config.canary
                    flowToken    = $config.sFT
                }) -ContentType 'application/x-www-form-urlencoded' -WebSession $Session -UserAgent $Agent -Headers @{ Origin = 'https://login.microsoft.com'; Referer = 'https://login.microsoft.com/' }
            }
            catch [Microsoft.PowerShell.Commands.HttpResponseException] {
                $submitCode = Get-FidoSubmissionErrorCode -Content $_.ErrorDetails?.Message
                if (-not $submitCode) {
                    $status = [int]$_.Exception.Response?.StatusCode
                    if ($status -ge 100 -and $status -le 599) {
                        throw "Passkey assertion submission failed (HTTP $status)."
                    }
                    throw 'Passkey assertion submission failed.'
                }
            }

            if ($submitCode) {
                throw "Entra rejected the passkey assertion submission. $(Get-M365SafeFailureDetail -ServiceCode $submitCode)"
            }

            $cookieCollection = $Session.Cookies.GetCookies([uri]'https://login.microsoftonline.com/')
            $estsCookie = $cookieCollection['ESTSAUTHPERSISTENT']
            if (-not $estsCookie -or [string]::IsNullOrWhiteSpace($estsCookie.Value)) {
                $submitCode = Get-FidoSubmissionErrorCode -Content (${submitResponse}?.Content)
                if ($submitCode) {
                    throw "Entra rejected the passkey assertion submission. $(Get-M365SafeFailureDetail -ServiceCode $submitCode)"
                }
                throw 'Passkey assertion submission completed without returning an ESTSAUTHPERSISTENT cookie.'
            }

            $submitFields = if ($submitResponse -and $submitResponse.Content) { Get-HiddenFormFieldMap -Html $submitResponse.Content } else { @{} }
            $submitAction = if ($submitResponse -and $submitResponse.Content) { Get-FormAction -Html $submitResponse.Content } else { $null }

            [pscustomobject]@{
                HiddenFields = $submitFields
                FormAction   = $submitAction
            }
        }

        if ($PSVersionTable.PSVersion.Major -lt 7) {
            throw 'Invoke-M365PasskeyAuthentication requires PowerShell 7.0 or later.'
        }

        $keyFile = Get-Item -LiteralPath $KeyFilePath -Force -ErrorAction Ignore
        if (-not $keyFile -or $keyFile.PSProvider.Name -ne 'FileSystem') {
            throw 'The passkey file could not be resolved.'
        }
        if ($keyFile.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw 'The passkey file cannot be a link or reparse point.'
        }

        $credentialJson = Get-Content -LiteralPath $keyFile.PSPath -Raw -ErrorAction Ignore
        if ($null -eq $credentialJson) {
            throw 'The passkey file could not be read.'
        }
        try {
            $credential = ConvertFrom-Json -InputObject $credentialJson -Depth 8 -ErrorAction Stop
        }
        catch {
            throw 'The passkey file does not contain valid JSON.'
        }

        $targetUser = if ($credential.PSObject.Properties.Name -contains 'username' -and $credential.username) {
            [string]$credential.username
        }
        elseif ($credential.PSObject.Properties.Name -contains 'userName' -and $credential.userName) {
            [string]$credential.userName
        }
        else {
            $null
        }
        if (-not $targetUser) {
            throw "The passkey file must include a username or userName value."
        }

        $rpId = if ($credential.PSObject.Properties.Name -contains 'relyingParty' -and $credential.relyingParty) {
            [string]$credential.relyingParty
        }
        elseif ($credential.PSObject.Properties.Name -contains 'rpId' -and $credential.rpId) {
            [string]$credential.rpId
        }
        else {
            'login.microsoft.com'
        }

        $rawUrl = if ($credential.PSObject.Properties.Name -contains 'url' -and $credential.url) {
            [string]$credential.url
        }
        else {
            "https://$rpId"
        }

        try {
            $originUri = [uri]$rawUrl
        }
        catch {
            throw 'The passkey file contains an invalid URL.'
        }
        $origin = $originUri.GetLeftPart([System.UriPartial]::Authority)

        $userHandle = if ($credential.PSObject.Properties.Name -contains 'userHandle' -and $credential.userHandle) {
            ([string]$credential.userHandle).TrimEnd('=') -replace '\+', '-' -replace '/', '_'
        }
        else {
            $null
        }
        if (-not $userHandle) {
            throw "The passkey file must include a userHandle value."
        }

        $credentialIdSource = if ($credential.PSObject.Properties.Name -contains 'credentialId' -and $credential.credentialId) {
            [string]$credential.credentialId
        }
        elseif ($credential.PSObject.Properties.Name -contains 'methodId' -and $credential.methodId) {
            [string]$credential.methodId
        }
        else {
            $null
        }
        if (-not $credentialIdSource) {
            throw "The passkey file must include a credentialId or methodId value."
        }

        $credentialId = ConvertFrom-UuidToBase64UrlString -Value $credentialIdSource
        $credentialId = ($credentialId.TrimEnd('=') -replace '\+', '-' -replace '/', '_')

        $useKeyVault = ($credential.PSObject.Properties.Name -contains 'keyVault') -and ($null -ne $credential.keyVault)
        $keyVaultInfo = $null
        $keyVaultToken = $null
        $privateKeyPem = $null

        if ($useKeyVault) {
            $keyVaultInfo = Resolve-KeyVaultKeyReference -KeyVault $credential.keyVault
            $keyVaultToken = Get-KeyVaultAccessToken -TenantId $KeyVaultTenantId -ClientId $KeyVaultClientId
        }
        else {
            $privateKeySource = if ($credential.PSObject.Properties.Name -contains 'privateKey' -and $credential.privateKey) {
                [string]$credential.privateKey
            }
            elseif ($credential.PSObject.Properties.Name -contains 'keyValue' -and $credential.keyValue) {
                [string]$credential.keyValue
            }
            else {
                $null
            }

            if (-not $privateKeySource) {
                throw "The passkey file must include either privateKey/keyValue or a keyVault definition."
            }

            try {
                $privateKeyPem = ConvertTo-PemPrivateKey -PrivateKey $privateKeySource
            }
            catch {
                throw 'Failed to parse the local private key from the passkey file.'
            }
        }

        $passkeyCredential = [pscustomobject]@{
            credentialId = $credentialId
            relyingParty = $rpId
            origin       = $origin
            userHandle   = $userHandle
            username     = $targetUser
        }

        $webSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        $webSession.UserAgent = $UserAgent
        $loginState = Get-PasskeyRequestState -Session $webSession -Agent $UserAgent
        Invoke-GetCredentialTypeRequest -Session $webSession -LoginState $loginState -Username $passkeyCredential.username -Agent $UserAgent

        $fidoState = Get-FidoChallengeState -Session $webSession -LoginState $loginState -PasskeyIds @($passkeyCredential.credentialId) -Username $passkeyCredential.username -Agent $UserAgent
        $allowedCredentials = @($fidoState.Config.arrFidoAllowList)
        $credentialIdStandardBase64 = [Convert]::ToBase64String((ConvertFrom-Base64UrlString -Value $passkeyCredential.credentialId))
        if ($allowedCredentials.Count -gt 0 -and $allowedCredentials -notcontains $credentialIdStandardBase64) {
            throw 'The supplied software passkey is not present in the ESTS FIDO allow list for this sign-in flow.'
        }

        $credentialCount = [uint32]0
        $counterFields = @('signatureCounter', 'signCount', 'counter') |
            Where-Object { $credential.PSObject.Properties[$_] }
        if (-not $useKeyVault -and $counterFields -and -not (Test-Json -Json $credentialJson -ErrorAction Ignore)) {
            throw 'The local passkey signature counter requires valid JSON.'
        }
        foreach ($field in $counterFields) {
            $property = $credential.PSObject.Properties[$field]
            if ($useKeyVault) {
                $credentialCount = [int]$property.Value
                break
            }
            $credentialCount = [Math]::Max($credentialCount, (ConvertTo-LocalPasskeyCounter -Value $property.Value))
        }

        $assertionParams = @{
            PasskeyCredential  = $passkeyCredential
            Challenge          = $fidoState.Config.sFidoChallenge
            SignatureCounter   = $credentialCount
            KeyVaultApiVersion = $KeyVaultApiVersion
        }
        $reservation = $null
        if ($useKeyVault) {
            $assertionParams.KeyVaultInfo = $keyVaultInfo
            $assertionParams.KeyVaultToken = $keyVaultToken
        }
        else {
            $assertionParams.PrivateKeyPem = $privateKeyPem
            $reservation = Lock-LocalPasskeyCounter -KeyPath $keyFile.FullName -CredentialCount $credentialCount
            $assertionParams.SignatureCounter = $reservation.Count
        }

        try {
            $assertion = Get-AssertionPayload @assertionParams
            $assertionResult = Submit-FidoAssertion -Session $webSession -FidoState $fidoState -Assertion $assertion -Agent $UserAgent
        }
        finally {
            if ($reservation -and $reservation.Lock) {
                [M365Internals.LocalPasskeyFileIO]::Release($reservation.Lock)
            }
        }
        return Complete-M365AdminPortalSignIn -WebSession $webSession -UserAgent $UserAgent -InitialHiddenFields $assertionResult.HiddenFields -InitialFormAction $assertionResult.FormAction
    }
}
