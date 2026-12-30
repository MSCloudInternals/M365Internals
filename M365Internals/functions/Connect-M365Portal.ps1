function Connect-M365Portal {
    <#
    .SYNOPSIS
        Connects to the Microsoft 365 admin portal with a browser (default), passkey, credentials, phone, TAP, SSO, cookies, or a session.

    .DESCRIPTION
        Establishes a reusable session for admin.cloud.microsoft by accepting either
        already-captured portal artifacts or by running one of the built-in Entra sign-in
        flows used by the Microsoft 365 admin center.

        Browser sign-in is the preferred/default connection path for interactive use.
        Supported connection paths include:
          - browser-derived admin portal cookies
          - an existing WebRequestSession
          - an ESTS authentication cookie
          - username/password with optional MFA
          - Temporary Access Pass
          - Microsoft Authenticator phone sign-in
          - interactive browser sign-in
          - browser-based SSO
          - local or Azure Key Vault-backed software passkey sign-in

        After the session is prepared, the cmdlet validates it against the same-origin
        portal bootstrap endpoints used by the admin experience and stores the live session
        for later M365Internals cmdlets. Use Test-M365PortalIdentity with trusted
        expected account and tenant IDs before relying on the connection.

    .PARAMETER RootAuthToken
        The RootAuthToken cookie value from admin.cloud.microsoft.

    .PARAMETER SPAAuthCookie
        The SPAAuthCookie cookie value from admin.cloud.microsoft.

    .PARAMETER OIDCAuthCookie
        The OIDCAuthCookie cookie value from admin.cloud.microsoft.

    .PARAMETER AjaxSessionKey
        The optional s.AjaxSessionKey cookie value from admin.cloud.microsoft. When omitted,
        the connection bootstrap flow will try to recover it from the existing portal session.

    .PARAMETER SessionId
        The optional s.SessID cookie value from admin.cloud.microsoft.

    .PARAMETER TenantId
        Required resource tenant GUID when supplied for sign-in. The authenticated shell
        must confirm it before the connection is stored. With direct portal cookies this
        supplies only s.UserTenantId metadata.

    .PARAMETER PortalRouteKey
        The optional x-portal-routekey cookie value from admin.cloud.microsoft.

    .PARAMETER WebSession
        An authenticated WebRequestSession that already contains the required admin portal cookies.
        Reconnecting with the active session stages an independent copy for validation.

    .PARAMETER ResetWebSession
        Revalidates an independent copy of the active session against its current tenant.
        Requires a connected session and preserves the original on failure.

    .PARAMETER EstsCookie
        Selects ESTS cookie sign-in. Alias: ESTS. Supply a plain or secure cookie
        by name or through the pipeline. The cookie alone also selects this flow.
        If Entra rejects account selection (160011), retry with -Browser and keep
        any requested -TenantId.

    .PARAMETER EstsAuthCookieValue
        The ESTSAUTHPERSISTENT cookie value from login.microsoftonline.com as plain text.

    .PARAMETER SecureEstsAuthCookieValue
        The ESTSAUTHPERSISTENT cookie value from login.microsoftonline.com as a secure string.

    .PARAMETER PromptForCredential
        Prompts for an Entra credential, or just the password if Username is supplied.

    .PARAMETER Credential
        A PSCredential object containing the username and password to submit through the
        Entra web sign-in flow.

    .PARAMETER Password
        The password to use with the explicit credential parameter set. Pair this with
        -Username or allow the cmdlet to prompt for the username interactively.

    .PARAMETER Username
        The username used by the credential, Temporary Access Pass, phone sign-in, or
        browser sign-in flows. When connecting from a captured portal cookie set, this
        also maps to the optional s.userid cookie value. UserId is retained as an alias
        for that cookie-based input.

    .PARAMETER TotpSecret
        Optional Base32-encoded TOTP secret used to automatically complete Authenticator
        app OTP challenges during credential-based sign-in.

    .PARAMETER MfaMethod
        Preferred MFA method for credential-based sign-in. Supported values are
        PhoneAppOTP, PhoneAppNotification, and OneWaySMS.

    .PARAMETER TimeoutSeconds
        Maximum time to wait for credential MFA, phone sign-in, browser sign-in, or SSO
        authentication to complete.

    .PARAMETER TemporaryAccessPass
        The Temporary Access Pass to use for Entra sign-in. Alias: TAP.

    .PARAMETER PhoneSignIn
        Uses the Microsoft Authenticator phone sign-in flow to obtain an ESTS-authenticated session.

    .PARAMETER Browser
        Waits for a complete admin portal session in a dedicated Chromium browser.
        Select the intended account and complete any MFA prompts. Alias: BrowserSignIn.

    .PARAMETER SSO
        Uses browser-based single sign-on to capture an authenticated admin portal session.
        Windows can use native device sign-in. Linux and macOS reuse sign-in state
        in a dedicated Chromium profile. Use Visible to sign in to that profile.
        If headless sign-in times out, retry with -Visible using the same profile
        and tenant. Verify the new connection with Test-M365PortalIdentity.

    .PARAMETER Passkey
        Selects software passkey sign-in. Alias: SoftwarePasskey.
        Supplying KeyFilePath alone also selects this flow.

    .PARAMETER KeyFilePath
        Path to a software passkey JSON file used for native Entra FIDO sign-in.

    .PARAMETER KeyVaultTenantId
        Optional Entra tenant ID used when acquiring a Key Vault access token through the
        Az module or Azure CLI for Azure Key Vault-backed passkeys.

    .PARAMETER KeyVaultClientId
        Optional client ID of a user-assigned managed identity used when acquiring a Key Vault
        access token from IMDS for Azure Key Vault-backed passkeys.

    .PARAMETER KeyVaultApiVersion
        Azure Key Vault REST API version used for the Sign operation when a Key Vault-backed
        passkey is supplied. Defaults to 7.4.

    .PARAMETER UserAgent
        The user agent string used for bootstrap requests.

    .PARAMETER SkipValidation
        Skips optional portal validation probes. Sign-in with an explicit TenantId
        still requires the shell tenant check.

    .PARAMETER BrowserPath
        Optional Chromium-based browser executable path or command name used by the browser
        and SSO authentication flows.

    .PARAMETER ProfilePath
        Optional browser profile path used by the browser or SSO authentication flows.

    .PARAMETER ResetProfile
        Clears the dedicated browser or SSO profile before launching the selected sign-in flow.

    .PARAMETER PrivateSession
        Uses a temporary private/incognito browser session for browser sign-in or a temporary
        isolated profile for SSO.

    .PARAMETER Visible
        Shows the browser window during SSO authentication instead of using the default headless launch.

    .EXAMPLE
        Connect-M365Portal

        Launches the preferred interactive browser sign-in flow and connects to the Microsoft 365 admin portal.

    .EXAMPLE
        Connect-M365Portal -RootAuthToken $root -SPAAuthCookie $spa -OIDCAuthCookie $oidc -AjaxSessionKey $ajax

        Connects by loading browser-derived admin.cloud.microsoft cookies into a web session.
        `AjaxSessionKey` is optional when the remaining portal cookies are already valid.

    .EXAMPLE
        Connect-M365Portal -WebSession $session

        Connects by reusing an existing web session that already contains the required portal cookies.

    .EXAMPLE
        Connect-M365Portal -ResetWebSession

        Rebuilds the active web session and verifies its tenant before replacing it.

    .EXAMPLE
        $secureCookie | Connect-M365Portal -EstsCookie

        Connects by exchanging an ESTSAUTHPERSISTENT cookie through the admin portal sign-in flow.

    .EXAMPLE
        Connect-M365Portal -PromptForCredential -MfaMethod PhoneAppNotification

        Prompts for credentials and requests Authenticator notification.

    .EXAMPLE
        Connect-M365Portal -Credential $credential -TotpSecret $totpSecret

        Connects by using the programmatic Entra credential flow with automatic Authenticator OTP handling.

    .EXAMPLE
        Connect-M365Portal -Username 'admin@contoso.com' -TAP $tap

        Connects by using a Temporary Access Pass and then bootstraps the Microsoft 365 admin session.

    .EXAMPLE
        Connect-M365Portal -PhoneSignIn -Username 'admin@contoso.com'

        Requests phone sign-in through Microsoft Authenticator.

    .EXAMPLE
        Connect-M365Portal -Browser -PrivateSession

        Launches a private browser session, waits for interactive sign-in, and captures the
        resulting admin portal authentication artifacts.

    .EXAMPLE
        Connect-M365Portal -SSO -Visible

        Launches a visible browser window and attempts to capture a Microsoft 365 admin session
        through browser-based single sign-on on Windows for now.

    .EXAMPLE
        Connect-M365Portal -Passkey -KeyFilePath '.\admin-kv.passkey' -KeyVaultTenantId '8612f621-73ca-4c12-973c-0da732bc44c2'

        Connects by using an Azure Key Vault-backed software passkey.

    .OUTPUTS
        M365Portal.Connection
        Returns details about the active admin portal connection. Username is the
        portal-provided sign-in name; SSO and cold browser sessions can return an
        opaque portal identifier. UserId carries the same value for compatibility
        with existing callers and the default connection view.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Portal cookie parameters are consumed through local helper closures inside the cmdlet process block')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates only the in-memory session state for the current PowerShell session')]
    [CmdletBinding(DefaultParameterSetName = 'BrowserSignIn')]
    [OutputType([pscustomobject])]
    param (
        [Parameter(Mandatory, ParameterSetName = 'PortalCookies')]
        [string]$RootAuthToken,

        [Parameter(Mandatory, ParameterSetName = 'PortalCookies')]
        [string]$SPAAuthCookie,

        [Parameter(Mandatory, ParameterSetName = 'PortalCookies')]
        [string]$OIDCAuthCookie,

        [Parameter(ParameterSetName = 'PortalCookies')]
        [string]$AjaxSessionKey,

        [Parameter(ParameterSetName = 'PortalCookies')]
        [string]$SessionId,

        [Parameter(ParameterSetName = 'PortalCookies')]
        [Parameter(ParameterSetName = 'EstsPlainText')]
        [Parameter(ParameterSetName = 'EstsSecureString')]
        [Parameter(ParameterSetName = 'Credential')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [Parameter(ParameterSetName = 'TemporaryAccessPass')]
        [Parameter(ParameterSetName = 'PhoneSignIn')]
        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [string]$TenantId,

        [Parameter(ParameterSetName = 'PortalCookies')]
        [string]$PortalRouteKey,

        [Parameter(Mandatory, ParameterSetName = 'WebSession')]
        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession,

        [Parameter(Mandatory, ParameterSetName = 'ResetWebSession')]
        [switch]$ResetWebSession,

        [Parameter(ParameterSetName = 'EstsPlainText')]
        [Parameter(ParameterSetName = 'EstsSecureString')]
        [Alias('ESTS')]
        [switch]$EstsCookie,

        [Parameter(Mandatory, ParameterSetName = 'EstsPlainText', ValueFromPipeline)]
        [string]$EstsAuthCookieValue,

        [Parameter(Mandatory, ParameterSetName = 'EstsSecureString', ValueFromPipeline)]
        [System.Security.SecureString]$SecureEstsAuthCookieValue,

        [Parameter(Mandatory, ParameterSetName = 'PromptForCredential')]
        [switch]$PromptForCredential,

        [Parameter(Mandatory, ParameterSetName = 'Credential')]
        [PSCredential]$Credential,

        [Parameter(Mandatory, ParameterSetName = 'CredentialExplicit')]
        [SecureString]$Password,

        [Parameter(ParameterSetName = 'PortalCookies')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [Parameter(ParameterSetName = 'TemporaryAccessPass')]
        [Parameter(ParameterSetName = 'PhoneSignIn')]
        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Alias('UserId')]
        [string]$Username,

        [Parameter(ParameterSetName = 'Credential')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [string]$TotpSecret,

        [Parameter(ParameterSetName = 'Credential')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [ValidateSet('PhoneAppOTP', 'PhoneAppNotification', 'OneWaySMS')]
        [string]$MfaMethod,

        [Parameter(Mandatory, ParameterSetName = 'TemporaryAccessPass')]
        [Alias('TAP')]
        [SecureString]$TemporaryAccessPass,

        [Parameter(Mandatory, ParameterSetName = 'PhoneSignIn')]
        [switch]$PhoneSignIn,

        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Alias('BrowserSignIn')]
        [switch]$Browser,

        [Parameter(Mandatory, ParameterSetName = 'SSO')]
        [switch]$SSO,

        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [Alias('SoftwarePasskey')]
        [switch]$Passkey,

        [Parameter(Mandatory, ParameterSetName = 'SoftwarePasskey')]
        [string]$KeyFilePath,

        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [string]$KeyVaultTenantId,

        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [string]$KeyVaultClientId,

        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [string]$KeyVaultApiVersion = '7.4',

        [Parameter()]
        [string]$UserAgent = (Get-M365DefaultUserAgent),

        [Parameter(ParameterSetName = 'PortalCookies')]
        [Parameter(ParameterSetName = 'WebSession')]
        [Parameter(ParameterSetName = 'EstsPlainText')]
        [Parameter(ParameterSetName = 'EstsSecureString')]
        [Parameter(ParameterSetName = 'Credential')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [Parameter(ParameterSetName = 'TemporaryAccessPass')]
        [Parameter(ParameterSetName = 'PhoneSignIn')]
        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [Parameter(ParameterSetName = 'SoftwarePasskey')]
        [switch]$SkipValidation,

        [Parameter(ParameterSetName = 'PhoneSignIn')]
        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [Parameter(ParameterSetName = 'Credential')]
        [Parameter(ParameterSetName = 'CredentialExplicit')]
        [Parameter(ParameterSetName = 'PromptForCredential')]
        [ValidateRange(30, 1800)]
        [int]$TimeoutSeconds = 300,

        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [string]$BrowserPath,

        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [string]$ProfilePath,

        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [switch]$ResetProfile,

        [Parameter(ParameterSetName = 'BrowserSignIn')]
        [Parameter(ParameterSetName = 'SSO')]
        [switch]$PrivateSession,

        [Parameter(ParameterSetName = 'SSO')]
        [switch]$Visible
    )

    process {
        function ConvertTo-PlainText {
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

        function Add-CookieToSession {
            param (
                [Parameter(Mandatory)]
                [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

                [Parameter(Mandatory)]
                [string]$Name,

                [Parameter(Mandatory)]
                [string]$Value,

                [Parameter(Mandatory)]
                [string]$Domain
            )

            $cookie = [System.Net.Cookie]::new($Name, $Value, '/', $Domain)
            $Session.Cookies.Add($cookie)
        }

        function Resolve-EstsAuthenticationArtifact {
            param (
                $Artifact
            )

            if ($null -eq $Artifact) {
                return [pscustomobject]@{
                    EstsAuthCookieValue = $null
                    WebSession          = $null
                }
            }

            if ($Artifact -is [string]) {
                return [pscustomobject]@{
                    EstsAuthCookieValue = [string]$Artifact
                    WebSession          = $null
                }
            }

            return [pscustomobject]@{
                EstsAuthCookieValue = if ($Artifact.PSObject.Properties['EstsAuthCookieValue']) { [string]$Artifact.EstsAuthCookieValue } else { $null }
                WebSession          = if ($Artifact.PSObject.Properties['WebSession']) { $Artifact.WebSession } else { $null }
            }
        }

        function New-PortalCookieSession {
            param (
                [Parameter(Mandatory)]
                [string]$ResolvedUserAgent
            )

            $session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
            $session.UserAgent = $ResolvedUserAgent

            Add-CookieToSession -Session $session -Name 'RootAuthToken' -Value $RootAuthToken -Domain 'admin.cloud.microsoft'
            Add-CookieToSession -Session $session -Name 'SPAAuthCookie' -Value $SPAAuthCookie -Domain 'admin.cloud.microsoft'
            Add-CookieToSession -Session $session -Name 'OIDCAuthCookie' -Value $OIDCAuthCookie -Domain 'admin.cloud.microsoft'
            if (-not [string]::IsNullOrWhiteSpace($AjaxSessionKey)) {
                Add-CookieToSession -Session $session -Name 's.AjaxSessionKey' -Value $AjaxSessionKey -Domain 'admin.cloud.microsoft'
            }

            if ($SessionId) {
                Add-CookieToSession -Session $session -Name 's.SessID' -Value $SessionId -Domain 'admin.cloud.microsoft'
            }
            if ($TenantId) {
                Add-CookieToSession -Session $session -Name 's.UserTenantId' -Value $TenantId -Domain 'admin.cloud.microsoft'
            }
            if ($Username) {
                Add-CookieToSession -Session $session -Name 's.userid' -Value $Username -Domain 'admin.cloud.microsoft'
            }
            if ($PortalRouteKey) {
                Add-CookieToSession -Session $session -Name 'x-portal-routekey' -Value $PortalRouteKey -Domain 'admin.cloud.microsoft'
            }

            $session
        }

        if ($PSCmdlet.ParameterSetName -ne 'PortalCookies' -and $PSBoundParameters.ContainsKey('TenantId')) {
            $resourceTenant = [guid]::Empty
            if (-not [guid]::TryParseExact($TenantId, 'D', [ref]$resourceTenant) -or $resourceTenant -eq [guid]::Empty) {
                throw 'Specify a nonempty resource tenant GUID.'
            }
        }

        try {
            switch ($PSCmdlet.ParameterSetName) {
                'ResetWebSession' {
                    if (-not $ResetWebSession -or -not $script:m365PortalSession -or -not $script:m365PortalConnection) {
                        throw 'No active Microsoft 365 portal session to reset. Run Connect-M365Portal first.'
                    }
                    $current = $script:m365PortalConnection
                    $candidate = Copy-M365PortalWebSession -WebSession $script:m365PortalSession
                    if (-not $PSBoundParameters.ContainsKey('UserAgent')) {
                        $UserAgent = $candidate.UserAgent
                    }
                    return Set-M365PortalConnectionSettings -WebSession $candidate -AuthSource $current.Source -AuthFlow $current.AuthFlow -RetainedProfilePath $script:m365PortalRetainedProfilePath -UserAgent $UserAgent -ResetWebSession
                }
                { $_ -in 'EstsPlainText', 'EstsSecureString' } {
                    $cookieValue = if ($_ -eq 'EstsSecureString') {
                        ConvertTo-PlainText -SecureString $SecureEstsAuthCookieValue
                    }
                    else {
                        $EstsAuthCookieValue
                    }
                    return Connect-M365AuthArtifactSet -EstsAuthCookieValue $cookieValue -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'EstsCookie' -FailureLabel 'ESTS authentication'
                }
                { $_ -in 'Credential', 'CredentialExplicit', 'PromptForCredential' } {
                    if ($_ -eq 'PromptForCredential') {
                        if (-not $PromptForCredential) {
                            throw 'Specify -PromptForCredential to request interactive credentials.'
                        }
                        if ($Username) {
                            $Password = Read-Host -AsSecureString "Password for $Username"
                        }
                        else {
                            $Credential = Get-Credential -Message 'Enter your Entra ID credentials for the Microsoft 365 admin portal'
                            if (-not $Credential) {
                                throw 'No credentials provided.'
                            }
                        }
                    }
                    if ($Credential) {
                        $Username = $Credential.UserName
                        $Password = $Credential.Password
                    }
                    if (-not $Username) {
                        $Username = Read-Host 'Username'
                    }
                    if (-not $Username) {
                        throw 'No username provided.'
                    }
                    if (-not $Password) {
                        throw 'No password provided.'
                    }

                    $credentialAuthParams = @{
                        Username  = $Username
                        Password  = $Password
                        UserAgent = $UserAgent
                    }
                    if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) {
                        $credentialAuthParams.TimeoutSeconds = $TimeoutSeconds
                    }
                    if (-not [string]::IsNullOrWhiteSpace($TotpSecret)) {
                        $credentialAuthParams.TotpSecret = $TotpSecret
                    }
                    if (-not [string]::IsNullOrWhiteSpace($MfaMethod)) {
                        $credentialAuthParams.MfaMethod = $MfaMethod
                    }

                    $estsAuth = Resolve-EstsAuthenticationArtifact -Artifact (Invoke-M365CredentialAuthentication @credentialAuthParams)
                    return Connect-M365AuthArtifactSet -EstsAuthCookieValue $estsAuth.EstsAuthCookieValue -EstsWebSession $estsAuth.WebSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'Credential' -FailureLabel 'Credential authentication'
                }
                'TemporaryAccessPass' {
                    $resolvedUsername = $Username
                    if (-not $resolvedUsername) {
                        $resolvedUsername = Read-Host 'Username'
                    }

                    if (-not $resolvedUsername) {
                        throw 'No username provided.'
                    }

                    # Domain discovery selects the TAP authority. Only an explicit TenantId pins the resource tenant.
                    $resolvedTenantId = if ($TenantId) { $TenantId } else { Resolve-M365TenantIdFromUsername -Username $resolvedUsername -UserAgent $UserAgent }
                    $estsAuth = Resolve-EstsAuthenticationArtifact -Artifact (Invoke-M365TemporaryAccessPassAuthentication -Username $resolvedUsername -TemporaryAccessPass $TemporaryAccessPass -TenantId $resolvedTenantId -UserAgent $UserAgent)
                    return Connect-M365AuthArtifactSet -EstsAuthCookieValue $estsAuth.EstsAuthCookieValue -EstsWebSession $estsAuth.WebSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'TemporaryAccessPass' -FailureLabel 'Temporary Access Pass authentication'
                }
                'PhoneSignIn' {
                    $resolvedUsername = $Username
                    if (-not $resolvedUsername) {
                        $resolvedUsername = Read-Host 'Username'
                    }

                    if (-not $resolvedUsername) {
                        throw 'No username provided.'
                    }

                    $phoneParams = @{
                        Username  = $resolvedUsername
                        UserAgent = $UserAgent
                    }
                    if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) {
                        $phoneParams.TimeoutSeconds = $TimeoutSeconds
                    }

                    $estsAuth = Resolve-EstsAuthenticationArtifact -Artifact (Invoke-M365PhoneSignInAuthentication @phoneParams)
                    return Connect-M365AuthArtifactSet -EstsAuthCookieValue $estsAuth.EstsAuthCookieValue -EstsWebSession $estsAuth.WebSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'PhoneSignIn' -FailureLabel 'Phone sign-in'
                }
                'BrowserSignIn' {
                    $browserParams = @{
                        UserAgent = $UserAgent
                    }
                    if ($PSBoundParameters.ContainsKey('Username')) {
                        $browserParams.Username = $Username
                    }
                    if ($TenantId) {
                        $browserParams.TenantId = $TenantId
                    }
                    if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) {
                        $browserParams.TimeoutSeconds = $TimeoutSeconds
                    }
                    if ($BrowserPath) {
                        $browserParams.BrowserPath = $BrowserPath
                    }
                    if ($ProfilePath) {
                        $browserParams.ProfilePath = $ProfilePath
                    }
                    if ($ResetProfile) {
                        $browserParams.ResetProfile = $true
                    }
                    if ($PrivateSession) {
                        $browserParams.PrivateSession = $true
                    }

                    $browserAuth = Invoke-M365BrowserAuthentication @browserParams
                    return Connect-M365AuthArtifactSet -PortalWebSession $browserAuth.PortalWebSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'BrowserSignIn' -RetainedProfilePath $browserAuth.RetainedProfilePath -ConnectionPreference PreferPortal -FailureLabel 'Browser sign-in'
                }
                'SSO' {
                    $ssoParams = @{
                        UserAgent = $UserAgent
                        Visible   = $Visible
                    }
                    if ($TenantId) {
                        $ssoParams.TenantId = $TenantId
                    }
                    if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) {
                        $ssoParams.TimeoutSeconds = $TimeoutSeconds
                    }
                    if ($BrowserPath) {
                        $ssoParams.BrowserPath = $BrowserPath
                    }
                    if ($ProfilePath) {
                        $ssoParams.ProfilePath = $ProfilePath
                    }
                    if ($ResetProfile) {
                        $ssoParams.ResetProfile = $true
                    }
                    if ($PrivateSession) {
                        $ssoParams.PrivateSession = $true
                    }

                    $ssoAuth = Invoke-M365SsoAuthentication @ssoParams
                    return Connect-M365AuthArtifactSet -PortalWebSession $ssoAuth.PortalWebSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'SSO' -RetainedProfilePath $ssoAuth.RetainedProfilePath -ConnectionPreference PreferPortal -FailureLabel 'SSO authentication'
                }
                'SoftwarePasskey' {
                    $passkeyParams = @{
                        KeyFilePath        = $KeyFilePath
                        KeyVaultApiVersion = $KeyVaultApiVersion
                        UserAgent          = $UserAgent
                    }
                    if ($KeyVaultTenantId) {
                        $passkeyParams.KeyVaultTenantId = $KeyVaultTenantId
                    }
                    if ($KeyVaultClientId) {
                        $passkeyParams.KeyVaultClientId = $KeyVaultClientId
                    }

                    $portalSession = Invoke-M365PasskeyAuthentication @passkeyParams
                    return Connect-M365AuthArtifactSet -PortalWebSession $portalSession -TenantId $TenantId -UserAgent $UserAgent -SkipValidation:$SkipValidation -AuthFlow 'SoftwarePasskey' -ConnectionPreference PreferPortal -FailureLabel 'Software passkey authentication'
                }
            }

            if ($PSCmdlet.ParameterSetName -eq 'PortalCookies') {
                $WebSession = New-PortalCookieSession -ResolvedUserAgent $UserAgent
            }
            elseif ([object]::ReferenceEquals($WebSession, $script:m365PortalSession)) {
                $WebSession = Copy-M365PortalWebSession -WebSession $WebSession
            }

            Set-M365PortalConnectionSettings -WebSession $WebSession -AuthSource $PSCmdlet.ParameterSetName -AuthFlow $PSCmdlet.ParameterSetName -UserAgent $UserAgent -SkipValidation:$SkipValidation
        }
        catch [Microsoft.PowerShell.Commands.HttpResponseException], [System.Net.Http.HttpRequestException], [System.UriFormatException] {
            throw "Microsoft 365 portal sign-in request failed. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }
    }
}
