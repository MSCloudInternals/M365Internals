function Get-M365SasProcessRequestState {
    <#
    .SYNOPSIS
        Selects the request state for the supplied SAS method.

    .DESCRIPTION
        Applies method-specific precedence to the available state objects. Returns null when no value
        is available.

    .PARAMETER SelectedMethod
        Method identifier string.

    .PARAMETER BeginAuth
        Service response object with method-specific state.

    .PARAMETER AuthState
        Parsed state object with fallback metadata.

    .OUTPUTS
        System.String. The selected opaque state value.

    .EXAMPLE
        Get-Command -Name Get-M365SasProcessRequestState -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SelectedMethod,

        [Parameter(Mandatory)]
        $BeginAuth,

        [Parameter(Mandatory)]
        $AuthState
    )

    if ($SelectedMethod -eq 'PhoneAppNotification' -and $BeginAuth.Ctx) {
        return [string]$BeginAuth.Ctx
    }

    if ($BeginAuth.MobileAppAuthDetails -and $BeginAuth.MobileAppAuthDetails.AuthAppState) {
        return [string]$BeginAuth.MobileAppAuthDetails.AuthAppState
    }

    if ($BeginAuth.Ctx) {
        return [string]$BeginAuth.Ctx
    }

    if ($AuthState.sCtx) {
        return [string]$AuthState.sCtx
    }

    return $null
}

function Add-M365UriQueryString {
    <#
    .SYNOPSIS
        Appends query components to URI text.

    .DESCRIPTION
        Selects the separator based on the existing query and preserves component order. The caller
        owns encoding.

    .PARAMETER Uri
        Original URI string.

    .PARAMETER Parameters
        Array of preformatted query component strings.

    .OUTPUTS
        System.String. URI text with the appended query.

    .EXAMPLE
        Get-Command -Name Add-M365UriQueryString -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri,

        [Parameter(Mandatory)]
        [string[]]$Parameters
    )

    $separator = if ($Uri -match '\?') { '&' } else { '?' }
    return ($Uri + $separator + ($Parameters -join '&'))
}

function Invoke-M365SasBeginAuth {
    <#
    .SYNOPSIS
        Obtains the initial SAS response for the selected method.

    .DESCRIPTION
        Normalizes recoverable duplicate responses and raises an error for service failures that
        prevent continuation.

    .PARAMETER SelectedMethod
        Method identifier string.

    .PARAMETER AuthState
        Parsed state object for the current request.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER Headers
        Hashtable of request headers.

    .PARAMETER BeginAuthUri
        Initial request URI as a string.

    .PARAMETER FailureLabel
        Optional string identifying the operation in diagnostics.

    .OUTPUTS
        System.Object. Initial SAS response with any normalization applied.

    .EXAMPLE
        Get-Command -Name Invoke-M365SasBeginAuth -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SelectedMethod,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [hashtable]$Headers,

        [Parameter(Mandatory)]
        [string]$BeginAuthUri,

        [string]$FailureLabel = 'MFA'
    )

    $beginBody = @{
        AuthMethodId = $SelectedMethod
        Method       = 'BeginAuth'
        ctx          = $AuthState.sCtx
        flowToken    = $AuthState.sFT
    } | ConvertTo-Json

    Write-Verbose 'Calling SAS/BeginAuth...'
    $beginAuth = Invoke-RestMethod -Debug:$false -Method Post `
        -Uri $BeginAuthUri `
        -Body $beginBody -ContentType 'application/json' `
        -Headers $Headers `
        -WebSession $Session -Verbose:$false

    $isPushDuplicateBeginAuth = (
        $SelectedMethod -eq 'PhoneAppNotification' -and
        $beginAuth -and
        $beginAuth.ErrCode -eq 500121 -and
        $beginAuth.ResultValue -eq 'UserAuthFailedDuplicateRequest' -and
        $beginAuth.FlowToken -and
        $beginAuth.Ctx
    )

    if ($isPushDuplicateBeginAuth) {
        Write-Verbose "BeginAuth returned UserAuthFailedDuplicateRequest for $FailureLabel. Continuing with polling using the returned continuation state."
        if (-not $beginAuth.SessionId -or $beginAuth.SessionId -eq '00000000-0000-0000-0000-000000000000') {
            $beginAuth.SessionId = $AuthState.sessionId
        }
    } elseif (-not $beginAuth.Success -and $beginAuth.ErrCode -ne 0) {
        throw "$FailureLabel BeginAuth failed. $(Get-M365SafeFailureDetail -ServiceCode $beginAuth.ErrCode)"
    }

    Write-Verbose "BeginAuth completed. Success=$([bool]$beginAuth.Success)."
    return $beginAuth
}

function Invoke-M365SasPushNotificationPolling {
    <#
    .SYNOPSIS
        Monitors push notification status for SAS.

    .DESCRIPTION
        Returns the successful response with the poll count and first poll timestamps in Unix
        milliseconds. Denial, failure and timeout raise errors.

    .PARAMETER SelectedMethod
        Method identifier string.

    .PARAMETER BeginAuth
        Initial SAS response object.

    .PARAMETER AuthState
        Parsed state object with polling settings.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER Headers
        Hashtable of request headers.

    .PARAMETER EndAuthUri
        Status request URI as a string.

    .PARAMETER Deadline
        Absolute polling cutoff as a DateTime.

    .PARAMETER PollingIntervalSeconds
        Integer delay before each poll, from 1 to 30 seconds. Defaults to 3.

    .PARAMETER FailureLabel
        Optional string identifying the operation in diagnostics.

    .PARAMETER TimeoutMessage
        Optional format string for the timeout error. Its argument is the total scheduled delay in
        seconds.

    .OUTPUTS
        System.Management.Automation.PSCustomObject. BeginAuth, PollCount, ProcessAuthPollStart and
        ProcessAuthPollEnd properties.

    .EXAMPLE
        Get-Command -Name Invoke-M365SasPushNotificationPolling -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SelectedMethod,

        [Parameter(Mandatory)]
        $BeginAuth,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [hashtable]$Headers,

        [Parameter(Mandatory)]
        [string]$EndAuthUri,

        [Parameter(Mandatory)]
        [datetime]$Deadline,

        [ValidateRange(1, 30)]
        [int]$PollingIntervalSeconds = 3,

        [string]$FailureLabel = 'Push notification',

        [string]$TimeoutMessage
    )

    $pollCount = 0
    $useGetForPushPolling = [bool]$AuthState.fSasEndAuthPostToGetSwitch
    $lastPollStart = $null
    $lastPollEnd = $null
    $processAuthPollStart = $null
    $processAuthPollEnd = $null

    while ((Get-Date) -lt $Deadline) {
        $pollCount++
        Start-Sleep -Seconds $PollingIntervalSeconds

        $pollStarted = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()

        if ($useGetForPushPolling) {
            $pollParams = @(
                "authMethodId=$([uri]::EscapeDataString($SelectedMethod))",
                "pollCount=$pollCount"
            )
            if ($lastPollStart) {
                $pollParams += "lastPollStart=$lastPollStart"
            }
            if ($lastPollEnd) {
                $pollParams += "lastPollEnd=$lastPollEnd"
            }

            $pollUri = Add-M365UriQueryString -Uri $EndAuthUri -Parameters $pollParams
            $pollBody = $null
            $pollResult = Invoke-RestMethod -Debug:$false -Method Get `
                -Uri $pollUri `
                -WebSession $Session -Verbose:$false

            $shouldFallbackToPostPolling = (
                $pollResult -and
                $pollResult.ErrCode -eq 500121 -and
                -not $pollResult.FlowToken -and
                -not $pollResult.SessionId -and
                -not $pollResult.Ctx
            )

            if ($shouldFallbackToPostPolling) {
                Write-Verbose 'Initial GET-based push polling failed without continuation state. Falling back to POST-based polling.'
                $useGetForPushPolling = $false
                $pollBody = @{
                    AuthMethodId = $SelectedMethod
                    Method       = 'EndAuth'
                    SessionId    = $BeginAuth.SessionId
                    FlowToken    = $BeginAuth.FlowToken
                    Ctx          = $BeginAuth.Ctx
                    PollCount    = $pollCount
                } | ConvertTo-Json

                $pollUri = $EndAuthUri
                $pollResult = Invoke-RestMethod -Debug:$false -Method Post `
                    -Uri $pollUri `
                    -Body $pollBody -ContentType 'application/json' `
                    -Headers $Headers `
                    -WebSession $Session -Verbose:$false
            }
        } else {
            $pollBody = @{
                AuthMethodId = $SelectedMethod
                Method       = 'EndAuth'
                SessionId    = $BeginAuth.SessionId
                FlowToken    = $BeginAuth.FlowToken
                Ctx          = $BeginAuth.Ctx
                PollCount    = $pollCount
            } | ConvertTo-Json

            $pollUri = $EndAuthUri
            $pollResult = Invoke-RestMethod -Debug:$false -Method Post `
                -Uri $pollUri `
                -Body $pollBody -ContentType 'application/json' `
                -Headers $Headers `
                -WebSession $Session -Verbose:$false
        }

        $pollEnded = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        if ($null -eq $processAuthPollStart) {
            $processAuthPollStart = $pollStarted
            $processAuthPollEnd = $pollEnded
        }
        $lastPollStart = $pollStarted
        $lastPollEnd = $pollEnded

        Write-Verbose "Poll ${pollCount}: Success=$([bool]$pollResult.Success)."

        if (Test-M365MfaAuthSucceeded -Response $pollResult) {
            return [pscustomobject]@{
                BeginAuth            = $pollResult
                PollCount            = $pollCount
                ProcessAuthPollStart = $processAuthPollStart
                ProcessAuthPollEnd   = $processAuthPollEnd
            }
        }

        if ($pollResult.ResultValue -ne 'AuthenticationPending') {
            throw "$FailureLabel was denied or failed."
        }

        if (-not $pollResult.Retry) {
            throw "$FailureLabel timed out. Retry is false."
        }
    }

    if ($TimeoutMessage) {
        throw ($TimeoutMessage -f ($pollCount * $PollingIntervalSeconds))
    }

    throw "$FailureLabel did not complete before the timeout expired."
}

function Invoke-M365SasProcessAuth {
    <#
    .SYNOPSIS
        Resolves the outcome of SAS response processing.

    .DESCRIPTION
        Requires request state and retains the final response and its parsed state alongside the
        outcome, including after a retry.

    .PARAMETER SelectedMethod
        Method identifier string.

    .PARAMETER Username
        Account name string.

    .PARAMETER BeginAuth
        SAS response object with the current method state.

    .PARAMETER AuthState
        Parsed state object for the current request.

    .PARAMETER Session
        Caller-owned WebRequestSession.

    .PARAMETER Headers
        Hashtable of request headers.

    .PARAMETER ProcessAuthUri
        Processing URI as a string.

    .PARAMETER MfaLastPollStart
        Nullable Int64 poll start time in Unix milliseconds.

    .PARAMETER MfaLastPollEnd
        Nullable Int64 poll end time in Unix milliseconds.

    .PARAMETER MissingProcessRequestMessage
        Optional error message string for missing request state.

    .OUTPUTS
        System.Management.Automation.PSCustomObject. Outcome, ProcessResponse and ProcessResponseState
        properties.

    .EXAMPLE
        Get-Command -Name Invoke-M365SasProcessAuth -Syntax
    #>
    [OutputType([object])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SelectedMethod,

        [Parameter(Mandatory)]
        [string]$Username,

        [Parameter(Mandatory)]
        $BeginAuth,

        [Parameter(Mandatory)]
        $AuthState,

        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$Session,

        [Parameter(Mandatory)]
        [hashtable]$Headers,

        [Parameter(Mandatory)]
        [string]$ProcessAuthUri,

        [Nullable[long]]$MfaLastPollStart,

        [Nullable[long]]$MfaLastPollEnd,

        [string]$MissingProcessRequestMessage = 'Authentication completed, but no ProcessAuth request state was returned.'
    )

    $processRequest = Get-M365SasProcessRequestState -SelectedMethod $SelectedMethod -BeginAuth $BeginAuth -AuthState $AuthState
    if (-not $processRequest) {
        throw $MissingProcessRequestMessage
    }

    $processBody = Get-M365ProcessAuthRequestBody `
        -SelectedMethod $SelectedMethod `
        -Username $Username `
        -ProcessRequest $processRequest `
        -BeginAuth $BeginAuth `
        -AuthState $AuthState `
        -MfaLastPollStart $MfaLastPollStart `
        -MfaLastPollEnd $MfaLastPollEnd

    $processContentType = if ($processBody -is [string]) {
        'application/json'
    } else {
        'application/x-www-form-urlencoded'
    }

    Write-Verbose 'Calling SAS/ProcessAuth...'
    $processResponse = Invoke-M365RedirectCapturingWebRequest `
        -Method Post `
        -Uri $ProcessAuthUri `
        -Body $processBody `
        -ContentType $processContentType `
        -Headers $Headers `
        -Session $Session

    $processResponseState = Get-M365AuthStateFromResponse -Response $processResponse

    if (Test-M365ProcessAuthRetryableError -ParsedState $processResponseState) {
        $formProcessBody = [ordered]@{
            type         = 22
            request      = $processRequest
            flowToken    = $BeginAuth.FlowToken
            canary       = $AuthState.canary
            hpgrequestid = $AuthState.correlationId
        }

        if ($SelectedMethod -eq 'PhoneAppNotification') {
            $formProcessBody['mfaAuthMethod'] = $SelectedMethod
            $formProcessBody['login'] = $Username
            $formProcessBody['sacxt'] = ''
            $formProcessBody['hideSmsInMfaProofs'] = 'false'
            if ($null -ne $MfaLastPollStart) {
                $formProcessBody['mfaLastPollStart'] = [string]$MfaLastPollStart
            }
            if ($null -ne $MfaLastPollEnd) {
                $formProcessBody['mfaLastPollEnd'] = [string]$MfaLastPollEnd
            }
            if ($null -ne $AuthState.i19) {
                $formProcessBody['i19'] = [string]$AuthState.i19
            }
        } else {
            $formProcessBody['ctx'] = $BeginAuth.Ctx
        }

        Write-Verbose 'ProcessAuth returned a retryable request parsing error. Retrying with login-form style field names.'
        $processResponse = Invoke-M365RedirectCapturingWebRequest `
            -Method Post `
            -Uri $ProcessAuthUri `
            -Body $formProcessBody `
            -ContentType 'application/x-www-form-urlencoded' `
            -Headers $Headers `
            -Session $Session

        $processResponseState = Get-M365AuthStateFromResponse -Response $processResponse
    }

    return [pscustomobject]@{
        Outcome              = Resolve-M365AuthenticationResponse -Response $processResponse -Session $Session
        ProcessResponse      = $processResponse
        ProcessResponseState = $processResponseState
    }
}
