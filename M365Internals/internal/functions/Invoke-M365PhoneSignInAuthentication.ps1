function Get-M365PhoneSignInJsonResponseObject {
    <#
    .SYNOPSIS
        Parses JSON from a phone sign-in response.

    .DESCRIPTION
        Accepts plain JSON or an embedded object. Missing or unparseable content returns null.

    .PARAMETER Response
        Response object with a Content property.

    .OUTPUTS
        System.Object. The parsed JSON value.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInJsonResponseObject -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param($Response)

    if ($null -eq $Response -or [string]::IsNullOrWhiteSpace($Response.Content)) {
        return $null
    }

    try {
        return $Response.Content | ConvertFrom-Json -Depth 30
    } catch {
        Write-Verbose 'Response content was not a plain JSON payload.'
    }

    if ($Response.Content -match '{(.*)}') {
        try {
            return $Matches[0] | ConvertFrom-Json -Depth 30
        } catch {
            Write-Verbose 'Embedded JSON payload could not be parsed.'
        }
    }

    return $null
}

function Get-M365PhoneSignInQueryValue {
    <#
    .SYNOPSIS
        Reads a named query value from URI text.

    .DESCRIPTION
        Decodes the first match and treats plus signs as spaces. An absent name returns null, while an
        empty value stays empty.

    .PARAMETER Uri
        URI string containing the query.

    .PARAMETER Name
        Literal, case-sensitive parameter name as a string.

    .OUTPUTS
        System.String. The decoded value.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInQueryValue -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $pattern = '(?:\?|&)' + [regex]::Escape($Name) + '=([^&]*)'
    $match = [regex]::Match($Uri, $pattern)
    if (-not $match.Success) {
        return $null
    }

    return [uri]::UnescapeDataString(($match.Groups[1].Value -replace '\+', ' '))
}

function Get-M365PhoneSignInBrowserHeaderSet {
    <#
    .SYNOPSIS
        Builds a set of optional browser headers.

    .DESCRIPTION
        Creates a fresh table for each call. Blank strings and unset switches contribute no entries.

    .PARAMETER Referer
        Referring URI string.

    .PARAMETER Origin
        Origin string.

    .PARAMETER Accept
        Accepted media types as a string.

    .PARAMETER SecFetchMode
        Fetch mode string.

    .PARAMETER SecFetchDest
        Fetch destination string.

    .PARAMETER SecFetchSite
        Fetch site relationship string.

    .PARAMETER IncludeUpgradeInsecureRequests
        Switch that includes the upgrade preference header.

    .PARAMETER IncludeSecFetchUser
        Switch that includes the user activation header.

    .OUTPUTS
        System.Collections.Hashtable. Header names and values.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInBrowserHeaderSet -Syntax
    #>
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [string]$Referer,

        [string]$Origin,

        [string]$Accept,

        [string]$SecFetchMode,

        [string]$SecFetchDest,

        [string]$SecFetchSite,

        [switch]$IncludeUpgradeInsecureRequests,

        [switch]$IncludeSecFetchUser
    )

    $headers = @{}
    if (-not [string]::IsNullOrWhiteSpace($Referer)) {
        $headers['Referer'] = $Referer
    }

    if (-not [string]::IsNullOrWhiteSpace($Origin)) {
        $headers['Origin'] = $Origin
    }

    if (-not [string]::IsNullOrWhiteSpace($Accept)) {
        $headers['Accept'] = $Accept
    }

    if (-not [string]::IsNullOrWhiteSpace($SecFetchMode)) {
        $headers['Sec-Fetch-Mode'] = $SecFetchMode
    }

    if (-not [string]::IsNullOrWhiteSpace($SecFetchDest)) {
        $headers['Sec-Fetch-Dest'] = $SecFetchDest
    }

    if (-not [string]::IsNullOrWhiteSpace($SecFetchSite)) {
        $headers['Sec-Fetch-Site'] = $SecFetchSite
    }

    if ($IncludeUpgradeInsecureRequests) {
        $headers['Upgrade-Insecure-Requests'] = '1'
    }

    if ($IncludeSecFetchUser) {
        $headers['Sec-Fetch-User'] = '?1'
    }

    return $headers
}

function Get-M365PhoneSignInDisplayNumber {
    <#
    .SYNOPSIS
        Validates a short display number.

    .DESCRIPTION
        Accepts one to three digits and preserves leading zeros. Missing or invalid input returns null.

    .PARAMETER Value
        Object whose string representation is checked.

    .OUTPUTS
        System.String. The validated digits.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInDisplayNumber -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        $Value
    )

    if ($null -eq $Value) {
        return $null
    }

    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }

    if ($text -notmatch '^\d{1,3}$') {
        return $null
    }

    return $text
}

function Get-M365PhoneSignInInputFieldMap {
    <#
    .SYNOPSIS
        Collects named response fields in source order.

    .DESCRIPTION
        Skips blank names and keeps the last value for each repeated name. Missing fields yield an
        empty map.

    .PARAMETER Response
        Response object with an optional InputFields collection.

    .OUTPUTS
        System.Collections.Specialized.OrderedDictionary. Field names and values as strings.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInInputFieldMap -Syntax
    #>
    [OutputType([ordered])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Response
    )

    $fields = [ordered]@{}
    if ($null -eq $Response -or $null -eq $Response.InputFields) {
        return $fields
    }

    foreach ($inputField in @($Response.InputFields)) {
        if ([string]::IsNullOrWhiteSpace($inputField.name)) {
            continue
        }

        $fields[[string]$inputField.name] = [string]$inputField.value
    }

    return $fields
}

function Get-M365PhoneSignInRemoteNgcState {
    <#
    .SYNOPSIS
        Locates RemoteNGC state in the available metadata.

    .DESCRIPTION
        Prefers the supplied response over cached state. Returns null when neither contains RemoteNGC
        data.

    .PARAMETER AuthState
        Parsed state object with cached metadata.

    .PARAMETER GctResponse
        Optional credential type response object.

    .OUTPUTS
        System.Object. The selected state object.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInRemoteNgcState -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState,

        $GctResponse
    )

    if ($GctResponse -and $GctResponse.Credentials -and $GctResponse.Credentials.RemoteNgcParams) {
        return $GctResponse.Credentials.RemoteNgcParams
    }

    if ($AuthState.oGetCredTypeResult -and $AuthState.oGetCredTypeResult.Credentials -and $AuthState.oGetCredTypeResult.Credentials.RemoteNgcParams) {
        return $AuthState.oGetCredTypeResult.Credentials.RemoteNgcParams
    }

    return $null
}

function Get-M365PhoneSignInFlowToken {
    <#
    .SYNOPSIS
        Selects the current opaque flow value.

    .DESCRIPTION
        Preserves a nonblank caller value and otherwise consults response and cached metadata. The
        result can be empty.

    .PARAMETER AuthState
        Parsed state object with fallback values.

    .PARAMETER GctResponse
        Optional credential type response object.

    .PARAMETER CurrentFlowToken
        Optional string already held by the caller.

    .OUTPUTS
        System.String. The selected value.

    .EXAMPLE
        Get-Command -Name Get-M365PhoneSignInFlowToken -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState,

        $GctResponse,

        [string]$CurrentFlowToken
    )

    if (-not [string]::IsNullOrWhiteSpace($CurrentFlowToken)) {
        return $CurrentFlowToken
    }

    if ($GctResponse -and -not [string]::IsNullOrWhiteSpace($GctResponse.FlowToken)) {
        return [string]$GctResponse.FlowToken
    }

    if ($AuthState.oGetCredTypeResult -and -not [string]::IsNullOrWhiteSpace($AuthState.oGetCredTypeResult.FlowToken)) {
        return [string]$AuthState.oGetCredTypeResult.FlowToken
    }

    return [string]$AuthState.sFT
}

function Test-M365PhoneSignInRemoteNgcChallengeSent {
    <#
    .SYNOPSIS
        Checks for evidence of a previously issued challenge.

    .DESCRIPTION
        Treats a missing or blank marker as false. This check describes local metadata only.

    .PARAMETER RemoteNgcParams
        Optional RemoteNGC metadata object.

    .OUTPUTS
        System.Boolean. True when the marker is present and nonblank.

    .EXAMPLE
        Get-Command -Name Test-M365PhoneSignInRemoteNgcChallengeSent -Syntax
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        $RemoteNgcParams
    )

    if (-not $RemoteNgcParams) {
        return $false
    }

    $entropyProperty = $RemoteNgcParams.PSObject.Properties['Entropy']
    if (-not $entropyProperty) {
        return $false
    }

    return -not [string]::IsNullOrWhiteSpace([string]$entropyProperty.Value)
}

function Invoke-M365PhoneSignInStartRemoteNgcChallenge {
    <#
    .SYNOPSIS
        Starts a RemoteNGC challenge and normalizes its result.

    .DESCRIPTION
        Requires a usable session reference in the result. Missing required state raises an error,
        while display information is optional.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER FlowToken
        Opaque string representing the current flow state.

    .PARAMETER RemoteNgcState
        Optional RemoteNGC metadata object.

    .PARAMETER AuthorizeUri
        Optional URI string describing the request context.

    .OUTPUTS
        System.Management.Automation.PSCustomObject. Normalized challenge state and the original
        response.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInStartRemoteNgcChallenge -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [string]$FlowToken,

        $RemoteNgcState,

        [string]$AuthorizeUri
    )

    $challengeUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlGetOneTimeCode
    if (-not $challengeUri) {
        throw 'Phone sign-in did not expose the RemoteNGC challenge endpoint.'
    }

    $headers = Get-M365EstsApiHeaderSet -AuthState $AuthState
    $headers['Origin'] = 'https://login.microsoftonline.com'
    $headers['Referer'] = if ($AuthorizeUri) {
        $AuthorizeUri
    } elseif ($AuthState.urlResume) {
        Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlResume
    } else {
        'https://login.microsoftonline.com/'
    }

    if ($AuthState.correlationId) {
        $headers['hpgrequestid'] = [string]$AuthState.correlationId
    }

    $challengeBody = [ordered]@{
        Channel         = 'Authenticator'
        OriginalRequest = [string]$AuthState.sCtx
        FlowToken       = [string]$FlowToken
    }
    if ($RemoteNgcState.SessionIdentifier) {
        $challengeBody['OldDeviceCode'] = [string]$RemoteNgcState.SessionIdentifier
    }
    $challengeBody = $challengeBody | ConvertTo-Json -Compress

    $challengeResponse = $null
    $sessionLookupKey = $null
    $lastError = $null
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $challengeResponse = Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $challengeUri -Method Post -WebSession $Session -Headers $headers -Body $challengeBody -ContentType 'application/json; charset=UTF-8' -ErrorAction Stop

        if ($challengeResponse.error -and $challengeResponse.error.code) {
            $lastError = "Phone sign-in challenge start failed. $(Get-M365SafeFailureDetail -ServiceCode $challengeResponse.error.code)"
            if ($attempt -lt 2) {
                Write-Verbose "GetOneTimeCode attempt $attempt failed; retrying."
                Start-Sleep -Seconds 2
                continue
            }
            throw $lastError
        }

        $sessionLookupKey = if (-not [string]::IsNullOrWhiteSpace([string]$challengeResponse.RemoteNgcParams.SessionIdentifier)) {
            [string]$challengeResponse.RemoteNgcParams.SessionIdentifier
        } elseif (-not [string]::IsNullOrWhiteSpace([string]$challengeResponse.SessionLookupKey)) {
            [string]$challengeResponse.SessionLookupKey
        } else {
            [string]$challengeResponse.DeviceCode
        }

        if (-not [string]::IsNullOrWhiteSpace($sessionLookupKey)) {
            break
        }

        if ($attempt -lt 2) {
            Write-Verbose "GetOneTimeCode attempt $attempt returned no session identifier, retrying..."
            Start-Sleep -Seconds 2
        }
    }

    $state = if ($null -ne $challengeResponse.State -and "$($challengeResponse.State)" -match '^\d+$') {
        [int]$challengeResponse.State
    } else {
        $null
    }

    $displayCode = if ($null -ne $challengeResponse.RemoteNgcParams.Entropy) {
        [string]$challengeResponse.RemoteNgcParams.Entropy
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$challengeResponse.DisplaySignForUI)) {
        [string]$challengeResponse.DisplaySignForUI
    } else {
        [string]$challengeResponse.UserCode
    }

    $returnedFlowToken = if (-not [string]::IsNullOrWhiteSpace([string]$challengeResponse.FlowToken)) {
        [string]$challengeResponse.FlowToken
    } else {
        [string]$FlowToken
    }

    if ([string]::IsNullOrWhiteSpace($sessionLookupKey)) {
        throw 'Phone sign-in challenge start did not return an active RemoteNGC session.'
    }

    return [pscustomobject]@{
        State             = $state
        SessionIdentifier = $sessionLookupKey
        DisplayCode       = $displayCode
        FlowToken         = $returnedFlowToken
        RawResponse       = $challengeResponse
    }
}

function Invoke-M365PhoneSignInGetCredentialType {
    <#
    .SYNOPSIS
        Retrieves credential type metadata for phone sign-in.

    .DESCRIPTION
        Returns the service response unchanged so callers can interpret optional properties. Request
        errors propagate to the caller.

    .PARAMETER Username
        Account name string.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER AuthorizeUri
        URI string describing the request context.

    .OUTPUTS
        System.Object. Credential type response.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInGetCredentialType -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [string]$AuthorizeUri
    )

    $countryCode = try {
        [System.Globalization.RegionInfo]::CurrentRegion.TwoLetterISORegionName
    } catch {
        'US'
    }

    $credHeaders = Get-M365EstsApiHeaderSet -AuthState $AuthState
    $credHeaders['Origin'] = 'https://login.microsoftonline.com'
    $credHeaders['Referer'] = $AuthorizeUri
    if ($AuthState.correlationId) {
        $credHeaders['hpgrequestid'] = [string]$AuthState.correlationId
    }

    $credentialTypeBody = [ordered]@{
        username                       = $Username
        isOtherIdpSupported            = $true
        checkPhones                    = $false
        isRemoteNGCSupported           = $true
        isCookieBannerShown            = $false
        isFidoSupported                = $true
        originalRequest                = $AuthState.sCtx
        country                        = $countryCode
        forceotclogin                  = $false
        isExternalFederationDisallowed = $false
        isRemoteConnectSupported       = $false
        federationFlags                = 0
        isSignup                       = $false
        flowToken                      = $AuthState.sFT
        isAccessPassSupported          = $true
        isQrCodePinSupported           = $true
    } | ConvertTo-Json -Compress

    return Invoke-RestMethod -Debug:$false -Verbose:$false -Uri 'https://login.microsoftonline.com/common/GetCredentialType?mkt=en-US' -Method Post -WebSession $Session -Headers $credHeaders -Body $credentialTypeBody -ContentType 'application/json; charset=UTF-8' -ErrorAction Stop
}

function Invoke-M365PhoneSignInFidoBootstrap {
    <#
    .SYNOPSIS
        Initializes the FIDO state used by phone sign-in.

    .DESCRIPTION
        Rejects incomplete initialization data. The result keeps the response and parsed state together
        and allows a missing display number.

    .PARAMETER Username
        Account name string.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER GctResponse
        Credential type response object with FIDO metadata.

    .OUTPUTS
        System.Management.Automation.PSCustomObject. Response, parsed state, resume URI and optional
        display number.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInFidoBootstrap -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        $GctResponse
    )

    $allowList = @($GctResponse.Credentials.FidoParams.AllowList)
    if (-not $allowList) {
        throw "Phone sign-in is not available for '$Username'. No Authenticator passkey credential was returned."
    }

    $verifyBody = [ordered]@{
        allowedIdentities            = 2
        canary                       = $AuthState.sFT
        serverChallenge              = $AuthState.sFT
        postBackUrl                  = $AuthState.urlPost
        postBackUrlAad               = $AuthState.urlPostAad
        postBackUrlMsa               = $AuthState.urlPostMsa
        cancelUrl                    = $(if ($AuthState.urlRefresh) { $AuthState.urlRefresh } else { $AuthState.urlLogin })
        resumeUrl                    = $(if ($AuthState.urlResume) { $AuthState.urlResume } else { $AuthState.urlLogin })
        correlationId                = $AuthState.correlationId
        credentialsJson              = ($allowList -join ',')
        ctx                          = $AuthState.sCtx
        username                     = $Username
        hasMsftAuthAppPasskey        = 1
        hasMsftAndroidAuthAppPasskey = 1
    }
    if ($AuthState.canary) {
        $verifyBody.loginCanary = $AuthState.canary
    }

    $verifyHeaders = Get-M365PhoneSignInBrowserHeaderSet `
        -Origin 'https://login.microsoftonline.com' `
        -Referer 'https://login.microsoftonline.com/' `
        -Accept 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7' `
        -IncludeUpgradeInsecureRequests

    $verifyResponse = Invoke-WebRequest -Debug:$false -UseBasicParsing -Uri 'https://login.microsoft.com/common/fido/get?uiflavor=Web' -Method Post -Body $verifyBody -Headers $verifyHeaders -WebSession $Session -MaximumRedirection 0 -SkipHttpErrorCheck -Verbose:$false
    if ($verifyResponse.StatusCode -ge 400) {
        throw "Phone sign-in initialization failed with HTTP $($verifyResponse.StatusCode)."
    }

    $verifyState = Get-M365AuthStateFromResponse -Response $verifyResponse
    if (-not $verifyState -or [string]::IsNullOrWhiteSpace($verifyState.urlResume)) {
        throw 'Phone sign-in did not return a resume URL.'
    }

    return [pscustomobject]@{
        Response   = $verifyResponse
        AuthState  = $verifyState
        ResumeUri  = [string]$verifyState.urlResume
        NumberCode = Get-M365PhoneSignInDisplayNumber (Get-M365PhoneSignInQueryValue -Uri $verifyState.urlResume -Name 'npc')
    }
}

function Test-M365PhoneSignInSasReady {
    <#
    .SYNOPSIS
        Checks whether phone sign-in state has the required SAS metadata.

    .DESCRIPTION
        Evaluates the parsed state locally. Missing or incomplete metadata yields false.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .OUTPUTS
        System.Boolean. True when all required metadata is present.

    .EXAMPLE
        Get-Command -Name Test-M365PhoneSignInSasReady -Syntax
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState
    )

    if (-not $AuthState) {
        return $false
    }

    $phoneAppNotificationProof = @($AuthState.arrUserProofs | Where-Object authMethodId -EQ 'PhoneAppNotification')
    return [bool](
        $phoneAppNotificationProof -and
        -not [string]::IsNullOrWhiteSpace($AuthState.urlBeginAuth) -and
        -not [string]::IsNullOrWhiteSpace($AuthState.urlEndAuth) -and
        -not [string]::IsNullOrWhiteSpace($AuthState.urlPost)
    )
}

function Test-M365PhoneSignInNativeBridgeFlow {
    <#
    .SYNOPSIS
        Identifies native bridge indicators in phone sign-in state.

    .DESCRIPTION
        Classifies the supplied metadata without probing the host. Missing state yields false.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .OUTPUTS
        System.Boolean. True when the state matches the native bridge criteria.

    .EXAMPLE
        Get-Command -Name Test-M365PhoneSignInNativeBridgeFlow -Syntax
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState
    )

    if (-not $AuthState) {
        return $false
    }

    return [bool](
        $AuthState.fIsPasskey -and (
            $AuthState.fEnableWebNativeBridgeInterstitialUx -or
            $AuthState.fEnableWebNativeBridgeLoadFix -or
            $AuthState.fEnableNativeBridgeErrors -or
            $AuthState.sCookieDomain -eq 'login.microsoft.com'
        )
    )
}

function Invoke-M365PhoneSignInSasAuthentication {
    <#
    .SYNOPSIS
        Adapts the shared SAS helpers for phone sign-in.

    .DESCRIPTION
        Passes the caller's deadline to the polling helper and keeps the optional display number
        separate from the resolved outcome.

    .PARAMETER Username
        Account name string.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER Deadline
        Absolute polling cutoff as a DateTime.

    .PARAMETER BootstrapNumberCode
        Optional fallback display string.

    .OUTPUTS
        System.Management.Automation.PSCustomObject. Outcome and DisplayNumber properties.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInSasAuthentication -Syntax
    #>
    [OutputType([object])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [datetime]$Deadline,

        [string]$BootstrapNumberCode
    )

    $selectedMethod = 'PhoneAppNotification'
    $sasHeaders = Get-M365EstsApiHeaderSet -AuthState $AuthState
    $loginReferer = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlPost
    if (-not $loginReferer) {
        $loginReferer = 'https://login.microsoftonline.com/common/login'
    }

    $browserHeaders = Get-M365PhoneSignInBrowserHeaderSet `
        -Origin 'https://login.microsoftonline.com' `
        -Referer $loginReferer `
        -Accept 'application/json, text/javascript, */*; q=0.01' `
        -SecFetchMode 'cors' `
        -SecFetchDest 'empty' `
        -SecFetchSite 'same-origin'

    foreach ($headerName in $browserHeaders.Keys) {
        $sasHeaders[$headerName] = $browserHeaders[$headerName]
    }

    $beginAuthUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlBeginAuth
    $endAuthUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlEndAuth
    $processUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlPost
    $beginAuth = Invoke-M365SasBeginAuth -SelectedMethod $selectedMethod -AuthState $AuthState -Session $Session -Headers $sasHeaders -BeginAuthUri $beginAuthUri -FailureLabel 'Phone sign-in'

    $displayNumber = if ($beginAuth.Entropy -and $beginAuth.Entropy -gt 0) {
        Get-M365PhoneSignInDisplayNumber -Value $beginAuth.Entropy
    } elseif ($BootstrapNumberCode) {
        Get-M365PhoneSignInDisplayNumber -Value $BootstrapNumberCode
    } else {
        $null
    }

    if ($displayNumber) {
        Write-Host "Approve the phone sign-in in Microsoft Authenticator and choose number $displayNumber."
    } else {
        Write-Host 'Approve the phone sign-in in Microsoft Authenticator.'
    }

    $pollOutcome = Invoke-M365SasPushNotificationPolling -SelectedMethod $selectedMethod -BeginAuth $beginAuth -AuthState $AuthState -Session $Session -Headers $sasHeaders -EndAuthUri $endAuthUri -Deadline $Deadline -FailureLabel 'Phone sign-in' -TimeoutMessage 'Phone sign-in did not complete before the timeout expired.'
    $beginAuth = $pollOutcome.BeginAuth
    $processAuthPollStart = $pollOutcome.ProcessAuthPollStart
    $processAuthPollEnd = $pollOutcome.ProcessAuthPollEnd

    Write-Host 'Phone sign-in approved.'

    $processOutcome = Invoke-M365SasProcessAuth -SelectedMethod $selectedMethod -Username $Username -BeginAuth $beginAuth -AuthState $AuthState -Session $Session -Headers $sasHeaders -ProcessAuthUri $processUri -MfaLastPollStart $processAuthPollStart -MfaLastPollEnd $processAuthPollEnd -MissingProcessRequestMessage 'Phone sign-in approval completed, but no ProcessAuth request state was returned.'

    return [pscustomobject]@{
        Outcome       = $processOutcome.Outcome
        DisplayNumber = $displayNumber
    }
}

function Test-M365PhoneSignInApproved {
    <#
    .SYNOPSIS
        Interprets the approval status of a poll response.

    .DESCRIPTION
        Returns false for recognized pending states. Denial and unexpected states raise errors.

    .PARAMETER PollResponse
        Response object containing the reported status.

    .OUTPUTS
        System.Boolean. True for approval.

    .EXAMPLE
        Get-Command -Name Test-M365PhoneSignInApproved -Syntax
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $PollResponse
    )

    switch ($PollResponse.AuthorizationState) {
        0 { return $false }
        2 { return $true }
        3 { return $false }
        6 { return $false }
        1 { throw 'Phone sign-in was denied.' }
        default { throw "Phone sign-in polling returned unexpected AuthorizationState '$($PollResponse.AuthorizationState)'." }
    }
}

function Invoke-M365PhoneSignInPollSession {
    <#
    .SYNOPSIS
        Waits for a terminal phone sign-in status.

    .DESCRIPTION
        Returns without pipeline output on approval. Unsupported state, denial and timeout raise
        errors. Reminders go to the host.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER SessionIdentifier
        Opaque session reference string.

    .PARAMETER Deadline
        Absolute polling cutoff as a DateTime.

    .PARAMETER PollingIntervalSeconds
        Integer delay between polls in seconds. Defaults to 1.

    .PARAMETER DisplayCode
        Optional display string for reminders.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInPollSession -Syntax
    #>
    [OutputType([void])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [string]$SessionIdentifier,

        [datetime]$Deadline,

        [int]$PollingIntervalSeconds = 1,

        [string]$DisplayCode
    )

    if ($AuthState.iRemoteNgcPollingType -ne 2) {
        throw "Phone sign-in exposed unsupported polling type '$($AuthState.iRemoteNgcPollingType)'."
    }

    $pollUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlSessionState
    if (-not $pollUri) {
        throw 'Phone sign-in did not expose a session polling endpoint.'
    }

    $headers = Get-M365EstsApiHeaderSet -AuthState $AuthState
    $pollUri = if ($pollUri -match '\?') {
        "${pollUri}&code=$([uri]::EscapeDataString($SessionIdentifier))"
    } else {
        "${pollUri}?code=$([uri]::EscapeDataString($SessionIdentifier))"
    }

    $reminderInterval = 10
    $nextReminder = (Get-Date).AddSeconds($reminderInterval)

    do {
        $pollResponse = Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $pollUri -Method Post -WebSession $Session -Headers $headers -Body (@{ DeviceCode = $SessionIdentifier } | ConvertTo-Json -Compress) -ContentType 'application/json; charset=UTF-8' -ErrorAction Stop
        if (Test-M365PhoneSignInApproved -PollResponse $pollResponse) {
            return
        }

        if ($DisplayCode -and (Get-Date) -ge $nextReminder) {
            Write-Host "  Waiting for Authenticator approval — choose number $DisplayCode"
            $nextReminder = (Get-Date).AddSeconds($reminderInterval)
        }

        Start-Sleep -Seconds $PollingIntervalSeconds
    } while ((Get-Date) -lt $Deadline)

    throw 'Phone sign-in did not complete before the timeout expired.'
}

function Invoke-M365PhoneSignInSubmitApprovedSession {
    <#
    .SYNOPSIS
        Submits an approved phone session and resolves the response.

    .DESCRIPTION
        Copies the supplied form fields into a new collection so the caller's table remains unchanged.
        The shared resolver defines the result shape.

    .PARAMETER Username
        Account name string.

    .PARAMETER AuthState
        Parsed phone sign-in state object.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER LoginFormFields
        Hashtable of original form fields.

    .PARAMETER FlowToken
        Opaque string representing the current flow state.

    .PARAMETER SessionIdentifier
        Opaque session reference string.

    .PARAMETER DisplayCode
        Optional display string associated with the session.

    .PARAMETER RemoteNgcDefaultType
        Integer RemoteNGC type identifier. Defaults to 1.

    .PARAMETER KeepMeSignedIn
        Switch representing the caller's persistence preference.

    .OUTPUTS
        System.Object. Resolved response outcome.

    .EXAMPLE
        Get-Command -Name Invoke-M365PhoneSignInSubmitApprovedSession -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [hashtable]$LoginFormFields,

        [Parameter(Mandatory)]
        [string]$FlowToken,

        [Parameter(Mandatory)]
        [string]$SessionIdentifier,

        [string]$DisplayCode,

        [int]$RemoteNgcDefaultType = 1,

        [switch]$KeepMeSignedIn
    )

    $body = [ordered]@{}
    foreach ($entry in $LoginFormFields.GetEnumerator()) {
        if ([string]::IsNullOrWhiteSpace($entry.Key)) {
            continue
        }

        $body[$entry.Key] = $entry.Value
    }

    $loginOptions = if ($KeepMeSignedIn) { 1 } else { 3 }
    $sessionIdentifierName = if ([string]::IsNullOrWhiteSpace($AuthState.sSessionIdentifierName)) { 'code' } else { [string]$AuthState.sSessionIdentifierName }

    $body['login'] = $Username
    $body['loginfmt'] = $Username
    $body['type'] = '21'
    $body['ps'] = '4'
    $body['LoginOptions'] = [string]$loginOptions
    $body['i13'] = if ($KeepMeSignedIn) { '1' } else { '0' }
    $body['flowToken'] = $FlowToken
    $body['ctx'] = [string]$AuthState.sCtx
    $body['canary'] = [string]$AuthState.canary
    $body['hpgrequestid'] = [string]$(if ($AuthState.correlationId) { $AuthState.correlationId } else { $AuthState.sessionId })
    $body['psRNGCDefaultType'] = [string]$RemoteNgcDefaultType
    $body['psRNGCEntropy'] = [string]$(if ($DisplayCode) { $DisplayCode } else { '' })
    $body['psRNGCSLK'] = $SessionIdentifier
    $body[$sessionIdentifierName] = $SessionIdentifier

    if ($AuthState.sUnauthSessionID) {
        $body['uaid'] = [string]$AuthState.sUnauthSessionID
    }

    $postUri = Resolve-M365AuthAbsoluteUri -Uri $AuthState.urlPost
    $submitResponse = Invoke-M365RedirectCapturingWebRequest -Uri $postUri -Method Post -Session $Session -Body $body -ContentType 'application/x-www-form-urlencoded'
    return Resolve-M365AuthenticationResponse -Response $submitResponse -Session $Session
}

function Invoke-M365PhoneSignInAuthentication {
    <#
    .SYNOPSIS
        Performs Microsoft Authenticator phone sign-in and returns the ESTS authentication cookie.

    .DESCRIPTION
        Starts the Microsoft 365 admin phone sign-in flow, selects the Microsoft Authenticator passkey-backed
        branch used for phone sign-in, shows the number returned by Entra ID when available, waits for the
        approval to complete, and returns the resulting ESTS authentication cookie.

        This is an internal function used by Connect-M365Portal -PhoneSignIn.

    .PARAMETER Username
        Username to display to the user while they complete the sign-in. This parameter is required.

    .PARAMETER TimeoutSeconds
        Maximum time to wait for the phone sign-in to complete.

    .PARAMETER UserAgent
        User-Agent string used for the underlying Entra ID web requests.

    .OUTPUTS
        PSCustomObject - contains the ESTS authentication cookie value and the authenticated web session.

    .EXAMPLE
        $cookie = Invoke-M365PhoneSignInAuthentication -Username 'admin@contoso.com'

        Starts phone sign-in, waits for Microsoft Authenticator approval, and returns the
        captured ESTS authentication artifacts.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    param(
        [string]$Username,

        [ValidateRange(30, 1800)]
        [int]$TimeoutSeconds = 300,

        [string]$UserAgent = (Get-M365DefaultUserAgent)
    )

    function New-PhoneSignInAuthenticationResult {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that shapes an in-memory authentication result only.')]
        param(
            [Parameter(Mandatory)]
            [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

            [Parameter(Mandatory)]
            [string]$CookieValue
        )

        New-M365EstsAuthenticationResult -WebSession $Session -EstsAuthCookieValue $CookieValue
    }

    if (-not $Username) {
        throw 'No username provided.'
    }

    $session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $session.UserAgent = $UserAgent

    Write-Host "Starting phone sign-in for $Username..."
    $loginState = Get-M365AdminLoginState -WebSession $session -Username $Username -UserAgent $UserAgent
    $authorizeUri = $loginState.LoginUrl
    $authResponse = $loginState.Response
    $authState = $loginState.Config
    if (-not $authState) {
        throw 'Unexpected response from the M365 admin portal authorize flow.'
    }

    if (Test-M365PhoneSignInSasReady -AuthState $authState) {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $sasOutcome = Invoke-M365PhoneSignInSasAuthentication -Username $Username -AuthState $authState -Session $session -Deadline $deadline
        $currentCookie = Get-M365BestEstsCookieValue -Session $session
        if ($currentCookie) {
            return New-PhoneSignInAuthenticationResult -Session $session -CookieValue $currentCookie
        }

        if ($sasOutcome.Outcome.AuthState -and $sasOutcome.Outcome.AuthState.sErrorCode) {
            throw "Phone sign-in failed. $(Get-M365SafeFailureDetail -ServiceCode $sasOutcome.Outcome.AuthState.sErrorCode)"
        }

        throw 'Phone sign-in completed, but no ESTS authentication cookie was captured.'
    }

    try {
        $credentialType = Invoke-M365PhoneSignInGetCredentialType -Username $Username -AuthState $authState -Session $session -AuthorizeUri $authorizeUri
    } catch {
        throw "GetCredentialType failed. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
    }

    # --- RemoteNGC / GetOneTimeCode → DeviceCodeStatus flow (preferred) ---
    $remoteNgcState = Get-M365PhoneSignInRemoteNgcState -AuthState $authState -GctResponse $credentialType
    $flowToken = Get-M365PhoneSignInFlowToken -AuthState $authState -GctResponse $credentialType

    if ($remoteNgcState -and $authState.urlGetOneTimeCode) {
        Write-Verbose 'RemoteNGC flow available — using GetOneTimeCode → DeviceCodeStatus path.'
        $challenge = Invoke-M365PhoneSignInStartRemoteNgcChallenge -AuthState $authState -Session $session -FlowToken $flowToken -RemoteNgcState $remoteNgcState -AuthorizeUri $authorizeUri
        $displayCode = Get-M365PhoneSignInDisplayNumber -Value $challenge.DisplayCode

        if ($displayCode) {
            Write-Host ''
            Write-Host '  ========================================'
            Write-Host "  Approve in Microsoft Authenticator: $displayCode"
            Write-Host '  ========================================'
            Write-Host ''
        } else {
            Write-Host 'Approve the phone sign-in in Microsoft Authenticator.'
        }

        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        Invoke-M365PhoneSignInPollSession -AuthState $authState -Session $session -SessionIdentifier $challenge.SessionIdentifier -Deadline $deadline -DisplayCode $displayCode

        Write-Host 'Phone sign-in approved.'

        $loginFormFields = Get-M365PhoneSignInInputFieldMap -Response $authResponse
        $submitResult = Invoke-M365PhoneSignInSubmitApprovedSession `
            -Username $Username `
            -AuthState $authState `
            -Session $session `
            -LoginFormFields $loginFormFields `
            -FlowToken $challenge.FlowToken `
            -SessionIdentifier $challenge.SessionIdentifier `
            -DisplayCode $displayCode

        $currentCookie = Get-M365BestEstsCookieValue -Session $session
        if ($currentCookie) {
            return New-PhoneSignInAuthenticationResult -Session $session -CookieValue $currentCookie
        }

        if ($submitResult.AuthState -and $submitResult.AuthState.sErrorCode) {
            throw "Phone sign-in login submission failed. $(Get-M365SafeFailureDetail -ServiceCode $submitResult.AuthState.sErrorCode)"
        }

        throw 'Phone sign-in completed and approved, but no ESTS authentication cookie was captured.'
    }

    # --- Fallback: fido/get bootstrap → SAS BeginAuth/EndAuth flow ---
    Write-Verbose 'RemoteNGC flow not available — falling back to FIDO bootstrap path.'
    $fidoBootstrap = Invoke-M365PhoneSignInFidoBootstrap -Username $Username -AuthState $authState -Session $session -GctResponse $credentialType
    $numberCode = Get-M365PhoneSignInDisplayNumber -Value $fidoBootstrap.NumberCode
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)

    if (Test-M365PhoneSignInSasReady -AuthState $fidoBootstrap.AuthState) {
        $sasOutcome = Invoke-M365PhoneSignInSasAuthentication -Username $Username -AuthState $fidoBootstrap.AuthState -Session $session -Deadline $deadline -BootstrapNumberCode $numberCode
        $currentCookie = Get-M365BestEstsCookieValue -Session $session
        if ($currentCookie) {
            return New-PhoneSignInAuthenticationResult -Session $session -CookieValue $currentCookie
        }

        if ($sasOutcome.Outcome.AuthState -and $sasOutcome.Outcome.AuthState.sErrorCode) {
            throw "Phone sign-in failed. $(Get-M365SafeFailureDetail -ServiceCode $sasOutcome.Outcome.AuthState.sErrorCode)"
        }

        throw 'Phone sign-in completed, but no ESTS authentication cookie was captured.'
    }

    $resumeHeaders = Get-M365PhoneSignInBrowserHeaderSet `
        -Referer 'https://login.microsoft.com/' `
        -Accept 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7' `
        -IncludeUpgradeInsecureRequests

    $resumeResponse = Invoke-M365RedirectCapturingWebRequest -Uri $fidoBootstrap.ResumeUri -Method Get -Session $session -Headers $resumeHeaders
    $resumeOutcome = Resolve-M365AuthenticationResponse -Response $resumeResponse -Session $session
    $currentAuthState = $resumeOutcome.AuthState
    if (-not $currentAuthState) {
        throw 'Phone sign-in did not return a usable RemoteNGC state after the resume step.'
    }

    if (Test-M365PhoneSignInSasReady -AuthState $currentAuthState) {
        $sasOutcome = Invoke-M365PhoneSignInSasAuthentication -Username $Username -AuthState $currentAuthState -Session $session -Deadline $deadline -BootstrapNumberCode $numberCode
        $currentCookie = Get-M365BestEstsCookieValue -Session $session
        if ($currentCookie) {
            return New-PhoneSignInAuthenticationResult -Session $session -CookieValue $currentCookie
        }

        if ($sasOutcome.Outcome.AuthState -and $sasOutcome.Outcome.AuthState.sErrorCode) {
            throw "Phone sign-in failed. $(Get-M365SafeFailureDetail -ServiceCode $sasOutcome.Outcome.AuthState.sErrorCode)"
        }

        throw 'Phone sign-in completed, but no ESTS authentication cookie was captured.'
    }

    if (Test-M365PhoneSignInNativeBridgeFlow -AuthState $fidoBootstrap.AuthState) {
        throw "Phone sign-in reached the login.microsoft.com FIDO/passkey interstitial, but that branch requires the browser-native passkey/Auth App bridge before the resume URL becomes inline PhoneAppNotification. Use Connect-M365Portal -Browser for this account or tenant."
    }

    $supportedMethods = @()
    if ($currentAuthState.arrUserProofs) {
        $supportedMethods = @(Get-M365SupportedMfaOption -AuthState $currentAuthState)
    }

    $offeredMethods = @($currentAuthState.arrUserProofs | ForEach-Object authMethodId | Where-Object { $_ } | Sort-Object -Unique)
    $offeredMethodsText = if ($offeredMethods) { $offeredMethods -join ', ' } else { 'none returned by service' }
    $supportedMethodsText = if ($supportedMethods) { ($supportedMethods | ForEach-Object AuthMethodId) -join ', ' } else { 'none' }

    throw "Phone sign-in did not transition into inline Authenticator approval after the resume step. Resume page '$($currentAuthState.pgid)' exposed supported inline methods '$supportedMethodsText' and offered methods '$offeredMethodsText'."
}
