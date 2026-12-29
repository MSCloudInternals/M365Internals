function Invoke-M365PortalRequest {
    <#
    .SYNOPSIS
        Sends a request to the Microsoft 365 admin portal.

    .DESCRIPTION
        Wraps Invoke-WebRequest for same-origin requests against admin.cloud.microsoft using the
        current M365Internals portal session and default headers. JSON responses are converted to
        objects automatically unless the raw web response is requested.

    .PARAMETER Path
        A portal-relative path such as '/admin/api/coordinatedbootstrap/shellinfo'.

    .PARAMETER Uri
        A fully qualified request URI.

    .PARAMETER Method
        The HTTP method to use.

    .PARAMETER Headers
        Additional headers to merge with the current portal connection headers.

    .PARAMETER Body
        An optional request body.

    .PARAMETER ContentType
        The request content type to use when a body is provided.

    .PARAMETER WebSession
        The web session to use. When omitted, the current portal connection session is used.

    .PARAMETER ValidationHeaders
        Supplies a candidate connection's default headers for bootstrap validation.

    .PARAMETER SkipConnectionRefresh
        Skips the normal refresh of the stored portal connection before the request is sent.
        This is used by internal validation probes to avoid recursive refresh loops.

    .PARAMETER SkipAutoHeal
        Skips the retry path that replays the portal bootstrap after authentication drift or
        unexpected HTML shell responses. This is used by internal validation probes.

    .PARAMETER SingleAttempt
        Sends the request once, with redirects, transport retries, and auto-healing disabled.

    .PARAMETER RawResponse
        Returns the full web response object instead of parsed content.

    .PARAMETER DateKind
        Use String for settings baselines to preserve the exact text of timestamp fields.

    .PARAMETER CacheReadContext
        Keeps dispatch and recovery on the connection captured by a cached read.

    .PARAMETER PreserveJsonArray
        Keeps a top-level JSON array intact, including empty and single-item arrays.

    .EXAMPLE
        Invoke-M365PortalRequest -Path '/admin/api/coordinatedbootstrap/shellinfo'

        Calls the shell info endpoint using the current portal session.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Path')]
        [string]$Path,

        [Parameter(Mandatory, ParameterSetName = 'Uri')]
        [string]$Uri,

        [ValidateSet('Get', 'Post', 'Put', 'Patch', 'Delete')]
        [string]$Method = 'Get',

        [hashtable]$Headers,

        $Body,

        [string]$ContentType,

        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession,

        [hashtable]$ValidationHeaders,

        [switch]$SkipConnectionRefresh,

        [switch]$SkipAutoHeal,

        [switch]$SingleAttempt,

        [switch]$RawResponse,

        [switch]$PreserveJsonArray,

        [ValidateSet('Default', 'String')]
        [string]$DateKind = 'Default',

        [hashtable]$CacheReadContext
    )

    $resolvedSession = if ($WebSession) { $WebSession } else { $script:m365PortalSession }
    if (-not $resolvedSession) {
        if ($script:m365SettingsReadbackContext) {
            Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext -WebSession $resolvedSession
        }
        throw 'No Microsoft 365 admin portal session is available. Run Connect-M365Portal first or provide -WebSession.'
    }

    $usingStoredSession = ($resolvedSession -eq $script:m365PortalSession)
    $allowAutoHeal = $usingStoredSession -and -not ($SkipAutoHeal -or $SingleAttempt)

    function Get-ResolvedPortalHeaders {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Private helper returns a merged header map for the current request.')]
        param()

        $baseHeaders = $ValidationHeaders ?? $script:m365PortalHeaders
        return Merge-M365PortalHeaderMap -Maps $baseHeaders, $Headers
    }

    function Get-PortalRequestStatusCode {
        param(
            $ErrorRecord
        )

        if ($null -eq $ErrorRecord -or -not $ErrorRecord.Exception -or -not $ErrorRecord.Exception.Response) {
            return $null
        }

        try {
            return [int]$ErrorRecord.Exception.Response.StatusCode
        }
        catch {
            return $null
        }
    }

    function Test-IsRetryablePortalRequestError {
        param(
            $ErrorRecord
        )

        $statusCode = Get-PortalRequestStatusCode -ErrorRecord $ErrorRecord
        if ($statusCode -in @(401, 403)) {
            return $true
        }

        $exceptionMessage = if ($ErrorRecord -and $ErrorRecord.Exception) {
            [string]$ErrorRecord.Exception.Message
        }
        else {
            ''
        }

        return ($exceptionMessage -match 'AjaxSessionKey|Unauthorized|Forbidden|authentication|authorization')
    }

    function Invoke-PortalRequestSelfHeal {
        if (-not $allowAutoHeal) {
            return $false
        }

        if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
        $bootstrapReplaySucceeded = $false
        try {
            $null = Invoke-M365PortalPostLandingBootstrap -WebSession $resolvedSession -UserAgent $resolvedSession.UserAgent
            $bootstrapReplaySucceeded = $true
        }
        catch {
            Write-Verbose "The portal self-heal bootstrap replay did not complete successfully. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }
        finally {
            if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
        }

        try {
            $null = Update-M365PortalConnectionSettings
            return $bootstrapReplaySucceeded
        }
        catch {
            Write-Verbose "Refreshing the stored portal connection after the self-heal attempt failed. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
            return $false
        }
        finally {
            if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
        }
    }

    $requestUri = Resolve-M365AdminPortalUri -Uri $Uri -Path $Path

    if ($script:m365SettingsReadbackContext) {
        if ($Method -ne 'Get') {
            $script:m365SettingsReadbackContext.Skipped = $true
            throw 'Settings readback can send only GET requests.'
        }
        Assert-M365AdminPortalUri -Uri $requestUri
        Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext -Uri $requestUri -WebSession $resolvedSession -Headers (Get-ResolvedPortalHeaders)
        # Readback can update local routing headers, but cannot bootstrap, retry, or redirect.
        $SingleAttempt = $true
        $allowAutoHeal = $false
        try {
            $null = Update-M365PortalConnectionSettings -SkipBootstrap -ErrorAction Stop
        }
        catch {
            Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext -Uri $requestUri -WebSession $resolvedSession -Headers (Get-ResolvedPortalHeaders)
            throw
        }
    }
    elseif ($usingStoredSession -and -not $SkipConnectionRefresh) {
        try {
            $null = Update-M365PortalConnectionSettings
        }
        finally {
            if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
        }

        if ($allowAutoHeal -and (Test-M365PortalConnectionNeedsRefresh -Connection $script:m365PortalConnection -Headers $script:m365PortalHeaders)) {
            $lastRefreshAttemptAt = if ($resolvedSession.PSObject.Properties['M365LastTokenRefreshAttemptAt']) {
                $resolvedSession.M365LastTokenRefreshAttemptAt
            }
            else {
                $null
            }
            $currentTokenFreshUntilUtc = if ($script:m365PortalConnection -and $script:m365PortalConnection.PSObject.Properties['TokenFreshUntilUtc']) {
                $script:m365PortalConnection.TokenFreshUntilUtc
            }
            else {
                $null
            }

            if (-not $lastRefreshAttemptAt -or $lastRefreshAttemptAt -lt (Get-Date).AddMinutes(-5)) {
                $resolvedSession | Add-Member -NotePropertyName M365LastTokenRefreshAttemptAt -NotePropertyValue (Get-Date) -Force
                Write-Verbose 'The observed portal freshness metadata indicates the session may be stale. Replaying the portal bootstrap before issuing the request.'
                if (Invoke-PortalRequestSelfHeal) {
                    if ($currentTokenFreshUntilUtc) {
                        $resolvedSession | Add-Member -NotePropertyName M365TokenRefreshSatisfiedUntilUtc -NotePropertyValue $currentTokenFreshUntilUtc -Force
                        if ($script:m365PortalConnection) {
                            $script:m365PortalConnection | Add-Member -NotePropertyName TokenRefreshSatisfiedUntilUtc -NotePropertyValue $currentTokenFreshUntilUtc -Force
                            $null = Set-M365PortalConnectionFreshness -Connection $script:m365PortalConnection
                        }
                    }
                }
            }
        }
    }

    $maxAttempts = if ($allowAutoHeal) { 2 } else { 1 }
    $response = $null
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $invokeParams = @{
            Uri         = $requestUri
            Method      = $Method
            WebSession  = $resolvedSession
            Headers     = (Get-ResolvedPortalHeaders)
            ErrorAction = 'Stop'
        }

        if ($PSBoundParameters.ContainsKey('Body')) {
            if ($PSBoundParameters.ContainsKey('ContentType')) {
                $invokeParams.ContentType = $ContentType
                $invokeParams.Body = $Body
            }
            elseif ($Body -is [string]) {
                $invokeParams.ContentType = 'application/json'
                $invokeParams.Body = $Body
            }
            else {
                $invokeParams.ContentType = 'application/json'
                $invokeParams.Body = ConvertTo-Json -InputObject $Body -Depth 100 -WarningAction Stop -ErrorAction Stop
            }
        }

        if ($SingleAttempt) {
            $previousMaximumRedirection = $resolvedSession.MaximumRedirection
            $previousMaximumRetryCount = $resolvedSession.MaximumRetryCount
            $invokeParams.MaximumRedirection = 0
            $invokeParams.MaximumRetryCount = 0
        }

        try {
            try {
                if ($SingleAttempt) {
                    $resolvedSession.MaximumRetryCount = 0
                }
                if ($script:m365SettingsReadbackContext) {
                    Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext -Uri $invokeParams.Uri -WebSession $invokeParams.WebSession -Headers $invokeParams.Headers
                }
                if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
                $response = Invoke-WebRequest -Debug:$false -Verbose:$false @invokeParams
            }
            finally {
                if ($SingleAttempt) {
                    $resolvedSession.MaximumRedirection = $previousMaximumRedirection
                    $resolvedSession.MaximumRetryCount = $previousMaximumRetryCount
                }
            }
        }
        catch {
            if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
            if ($attempt -lt $maxAttempts -and (Test-IsRetryablePortalRequestError -ErrorRecord $_) -and (Invoke-PortalRequestSelfHeal)) {
                Write-Verbose "The portal request returned an authentication-related failure. Retrying once after refreshing the portal session state."
                continue
            }

            throw "Portal request failed ($Method). $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }
        $status = $response.PSObject.Properties['StatusCode']
        if ($status -and $status.Value -eq [System.Net.HttpStatusCode]::NoContent) {
            if ($RawResponse) {
                return $response
            }
            return
        }

        if (($attempt -lt $maxAttempts -or -not $RawResponse) -and (Test-M365PortalUnexpectedHtmlShell -Content $response.Content)) {
            if ($attempt -lt $maxAttempts -and (Invoke-PortalRequestSelfHeal)) {
                Write-Verbose 'The portal request returned the admin HTML shell instead of the expected payload. Retrying once after refreshing the portal session state.'
                continue
            }
            if (-not $RawResponse) {
                throw "Portal request failed ($Method). Received the admin HTML shell instead of the expected payload."
            }
        }

        break
    }

    if ($RawResponse) {
        return $response
    }

    $responseContentType = $response.Headers['Content-Type']
    if ($responseContentType -match '^\s*[^/;\s]+/(?:json|x-json|[^;\s]+\+json)\s*(?:;|$)') {
        if ([string]::IsNullOrWhiteSpace($response.Content)) {
            return
        }
        try {
            return ConvertFrom-Json -InputObject $response.Content -NoEnumerate:$PreserveJsonArray -DateKind $DateKind -ErrorAction Stop
        }
        catch {
            throw "Portal request failed ($Method). Could not decode the declared JSON response."
        }
    }

    $response.Content
}
