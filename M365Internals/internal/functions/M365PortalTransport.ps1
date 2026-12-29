function Assert-M365AdminPortalUri {
    <#
    .SYNOPSIS
        Validates the origin of an admin portal request.

    .DESCRIPTION
        Throws unless the URI uses HTTPS on port 443 at admin.cloud.microsoft
        and contains no user information.

    .PARAMETER Uri
        Absolute request URI to check.

    .EXAMPLE
        Assert-M365AdminPortalUri -Uri $sampleUri
    #>
    param (
        [Parameter(Mandatory)]
        [string]$Uri
    )

    $parsedUri = $null
    if (-not [System.Uri]::TryCreate($Uri, [System.UriKind]::Absolute, [ref]$parsedUri) -or
        $parsedUri.Scheme -ne 'https' -or
        $parsedUri.DnsSafeHost -ne 'admin.cloud.microsoft' -or
        $parsedUri.Port -ne 443 -or
        -not [string]::IsNullOrEmpty($parsedUri.UserInfo)) {
        throw 'The request URI must use HTTPS and the admin.cloud.microsoft origin.'
    }
}

function Resolve-M365AdminPortalUri {
    <#
    .SYNOPSIS
        Builds the admin request URL without re-escaping it.
    .DESCRIPTION
        Keeps an explicit URI intact or prefixes a path with the portal origin.
        The caller handles any origin checks.
    .PARAMETER Uri
        Explicit request URI.
    .PARAMETER Path
        Portal path with an optional leading slash.
    .EXAMPLE
        Resolve-M365AdminPortalUri -Path '/admin/api/example'
    #>
    param([string]$Uri, [string]$Path)

    if ($Uri) { return $Uri }
    if (-not $Path.StartsWith('/')) { $Path = "/$Path" }
    return "https://admin.cloud.microsoft$Path"
}

function Merge-M365PortalHeaderMap {
    <#
    .SYNOPSIS
        Combines request headers in order.
    .DESCRIPTION
        Returns a fresh case-insensitive hashtable. Later maps override earlier ones.
    .PARAMETER Maps
        Header dictionaries in order of increasing precedence. Null maps are skipped.
    .EXAMPLE
        Merge-M365PortalHeaderMap -Maps $defaults, $overrides
    #>
    param([System.Collections.IDictionary[]]$Maps)

    $merged = @{}
    foreach ($map in $Maps) {
        if ($null -eq $map) { continue }
        foreach ($entry in $map.GetEnumerator()) {
            $merged[$entry.Key] = $entry.Value
        }
    }
    return $merged
}

function Get-M365DefaultUserAgent {
    <#
    .SYNOPSIS
        Returns the default browser-compatible User-Agent string used by non-browser auth flows.

    .DESCRIPTION
        Returns the shared Windows Edge-style User-Agent string used by the non-browser
        authentication helpers when the caller does not explicitly override -UserAgent.
        This avoids the native PowerShell User-Agent, which can be blocked by Conditional Access.

    .OUTPUTS
        String. The default User-Agent value.

    .EXAMPLE
        Get-M365DefaultUserAgent

        Returns the default browser-compatible User-Agent string.
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param()

    # The native WebRequestSession default advertises PowerShell/<version>, which can be blocked by Conditional Access.
    # Use a browser-compatible Windows Edge UA for the non-browser auth flows unless the caller explicitly overrides it.
    return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36 Edg/142.0.0.0'
}

function Resolve-M365PortalRequestContext {
    <#
    .SYNOPSIS
        Resolves a portal header context from an x-adminapp-request value.

    .DESCRIPTION
        Maps the originating page path to a context name used by Get-M365PortalContextHeaders.
        Returns Homepage for blank or unrecognized paths.

    .PARAMETER AdminAppRequest
        The x-adminapp-request value observed for the originating page.

    .EXAMPLE
        Resolve-M365PortalRequestContext -AdminAppRequest '/MicrosoftSearch/sample'

        Returns MicrosoftSearch for a path under the search page.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [string]$AdminAppRequest = '/homepage'
    )

    if ([string]::IsNullOrWhiteSpace($AdminAppRequest)) {
        return 'Homepage'
    }

    switch -Regex ($AdminAppRequest) {
        '^/MicrosoftSearch($|/)' { return 'MicrosoftSearch' }
        '^/Settings/enhancedRestore($|/)' { return 'EnhancedRestore' }
        '^/Settings/OrganizationProfile/:/Settings/L1/DataLocation($|/)' { return 'DataLocation' }
        '^/brandcenter($|/)' { return 'BrandCenter' }
        '^/Settings/Services/:/Settings/L1/OfficeOnline($|/)' { return 'OfficeOnline' }
        '^/viva($|/)' { return 'Viva' }
        default { return 'Homepage' }
    }
}

function Get-M365PortalContextHeaders {
    <#
    .SYNOPSIS
        Builds request headers for common Microsoft 365 admin portal contexts.

    .DESCRIPTION
        Returns the HAR-aligned header sets used by homepage, search, backup, Brand center,
        Office Online, Viva, and tenant data-location requests. These headers can be merged
        with the current portal session headers or used directly when a caller already has an
        AjaxSessionKey value.

    .PARAMETER Context
        The portal context to build headers for.

    .PARAMETER AjaxSessionKey
        Includes the AjaxSessionKey header when provided.

    .EXAMPLE
        Get-M365PortalContextHeaders -Context Homepage

        Returns the homepage request headers.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'ContextHeaders is a fixed internal helper name used throughout the module')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Homepage', 'MicrosoftSearch', 'Viva', 'DataLocation', 'EnhancedRestore', 'BrandCenter', 'OfficeOnline')]
        [string]$Context,

        [string]$AjaxSessionKey
    )

    $headers = @{
        Accept                 = 'application/json;odata=minimalmetadata, text/plain, */*'
        'x-edge-shopping-flag' = '1'
    }

    $hostDefaults = if ($Context -ne 'DataLocation') {
        @{
            'Cache-Control'       = 'no-cache'
            Pragma                = 'no-cache'
            Referer               = 'https://admin.cloud.microsoft/?'
            'x-ms-mac-appid'      = '050829af-7f24-4897-8f81-732bf47719ad'
            'x-ms-mac-hostingapp' = 'M365AdminPortal'
            'x-ms-mac-target-app' = 'MAC'
            'x-ms-mac-version'    = 'host-mac_2026.4.2.8'
        }
    }

    $contextHeaders = switch ($Context) {
        Homepage { @{ 'x-adminapp-request' = '/homepage' } }
        # Viva has not yet been recaptured with a distinct host profile, so keep the
        # current homepage host metadata until a blade-specific capture is available.
        Viva { @{ 'x-adminapp-request' = '/viva' } }
        MicrosoftSearch {
            @{
                'x-adminapp-request' = '/MicrosoftSearch'
                'x-ms-mac-appid'     = '36051945-c7f8-4505-8a9b-23f8ba62271e'
            }
        }
        EnhancedRestore {
            @{
                'x-adminapp-request' = '/Settings/enhancedRestore'
                'x-ms-mac-appid'     = '08a68b73-8058-4c59-8bd5-7b6833e2af21'
            }
        }
        BrandCenter {
            @{
                Referer               = 'https://admin.cloud.microsoft/'
                'x-adminapp-request'  = '/brandcenter'
                'x-ms-mac-appid'      = '9f8918eb-b2b7-4b90-b5bd-86b38f6d4d23'
                'x-ms-mac-target-app' = 'SPO'
            }
        }
        OfficeOnline {
            @{
                'x-adminapp-request' = '/Settings/Services/:/Settings/L1/OfficeOnline'
                'x-ms-mac-appid'     = '3fda709f-4f6c-4ba7-8da3-b3d031a4d675'
            }
        }
        DataLocation {
            @{
                Referer              = 'https://admin.cloud.microsoft/'
                'x-adminapp-request' = '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($AjaxSessionKey)) {
        $headers['AjaxSessionKey'] = $AjaxSessionKey
    }

    return Merge-M365PortalHeaderMap -Maps $headers, $hostDefaults, $contextHeaders
}

function Get-M365HttpStatusFromMessage {
    <#
    .SYNOPSIS
        Extracts a diagnostic HTTP status from a provider message.

    .DESCRIPTION
        Recognizes explicit HTTP status markers and exact access errors.
        Returns only the number, or null when no status is recognized.

    .PARAMETER Message
        Provider message to inspect.

    .EXAMPLE
        Get-M365HttpStatusFromMessage -Message 'HTTP 429'
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param ([string]$Message)

    if ($Message -match '(?i)\b(?:HTTP(?:\s+error)?\s+|status code(?: does not indicate success)?\s*:\s*)(?<Status>[1-5][0-9]{2})\b') {
        return [int]$Matches.Status
    }
    elseif ($Message -eq 'Unauthorized') {
        return 401
    }
    elseif ($Message -eq 'Forbidden') {
        return 403
    }
    return $null
}

function Get-M365SafeFailureDetail {
    <#
    .SYNOPSIS
        Formats non-sensitive details from a failed portal or authentication operation.

    .DESCRIPTION
        Retains only recognized HTTP status, service code, or transport category. It never
        returns the original exception text, headers, request URL, or response body.

    .PARAMETER ErrorRecord
        The error record from a transport or provider operation.

    .PARAMETER Message
        An existing provider error message to summarize without returning its text.

    .PARAMETER HttpStatusCode
        A known HTTP status code.

    .PARAMETER ServiceCode
        A numeric identity-service error code.

    .EXAMPLE
        Get-M365SafeFailureDetail -ErrorRecord $_

        Produces a safe detail for a portal error message.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [System.Management.Automation.ErrorRecord]$ErrorRecord,

        [string]$Message,

        [nullable[int]]$HttpStatusCode,

        [string]$ServiceCode
    )

    if ($PSBoundParameters.ContainsKey('ServiceCode')) {
        if ($ServiceCode -match '\A-?[0-9]{1,8}\z') {
            return "Service error code: $ServiceCode."
        }
        return 'No recognized service error code was returned.'
    }

    $exception = $null
    if ($ErrorRecord) {
        $exception = $ErrorRecord.Exception
        $Message = $exception.Message

        if ($exception -is [Microsoft.PowerShell.Commands.HttpResponseException] -and $exception.Response) {
            $HttpStatusCode = [int]$exception.Response.StatusCode
        }
        elseif ($exception -is [System.Net.Http.HttpRequestException] -and $exception.StatusCode) {
            $HttpStatusCode = [int]$exception.StatusCode
        }
    }

    if (-not $HttpStatusCode) {
        $HttpStatusCode = Get-M365HttpStatusFromMessage -Message $Message
    }

    if ($HttpStatusCode -ge 100 -and $HttpStatusCode -le 599) {
        $statusName = [Enum]::GetName([System.Net.HttpStatusCode], [int]$HttpStatusCode) ?? 'Unknown'
        return "HTTP $HttpStatusCode ($statusName)."
    }
    if ($exception -is [System.TimeoutException] -or $exception -is [System.OperationCanceledException]) {
        return 'The operation timed out or was canceled.'
    }
    if ($exception -is [System.UriFormatException]) {
        return 'The request URL was invalid.'
    }

    return 'No HTTP status was available.'
}

function Get-M365AdminPortalData {
    <#
    .SYNOPSIS
        Retrieves cached data from a Microsoft 365 admin portal endpoint.

    .DESCRIPTION
        Wraps portal requests against admin.cloud.microsoft by reusing the current portal
        session, merging optional headers, and caching successful responses.

    .PARAMETER Path
        The portal-relative path or fully qualified URI to query.

    .PARAMETER CacheKey
        The cache key used to store the retrieved response.

    .PARAMETER CacheMinutes
        The number of minutes that a successful response remains valid in cache.

    .PARAMETER Headers
        Optional request headers to merge with the current portal headers.

    .PARAMETER Method
        The HTTP method to use for the request.

    .PARAMETER Body
        Optional request body for non-GET requests.

    .PARAMETER ContentType
        Optional request content type when a body is supplied.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER PreserveJsonArray
        Preserves a top-level JSON array through the request and cache. Use a dedicated cache key.

    .PARAMETER FailurePrefix
        Optional prefix for the sanitized request failure message.

    .EXAMPLE
        Get-M365AdminPortalData -Path '/admin/api/settings/apps/bookings' -CacheKey 'Example'

        Retrieves the Bookings app settings payload and caches the response.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$CacheKey,

        [Parameter()]
        [ValidateRange(1, 1440)]
        [int]$CacheMinutes = 15,

        [Parameter()]
        [hashtable]$Headers,

        [Parameter()]
        [ValidateSet('Get', 'Post', 'Put', 'Patch', 'Delete')]
        [string]$Method = 'Get',

        [Parameter()]
        $Body,

        [Parameter()]
        [string]$ContentType,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$PreserveJsonArray,

        [Parameter()]
        [string]$FailurePrefix = 'Failed to retrieve M365 admin portal data for the requested endpoint.'
    )

    begin {
        $readContext = if (-not $script:m365SettingsReadbackContext) { Initialize-M365CacheReadContext }
    }

    process {
        if ($Force) {
            Write-Verbose 'Force parameter specified, bypassing cache'
            Clear-M365Cache -CacheKey $CacheKey
        }
        elseif (-not $script:m365SettingsReadbackContext) {
            $currentCacheValue = Get-M365Cache -CacheKey $CacheKey -ErrorAction SilentlyContinue
            if ($currentCacheValue -and $currentCacheValue.NotValidAfter -gt (Get-Date)) {
                Write-Verbose 'Using cached Microsoft 365 admin portal data.'
                if ($PreserveJsonArray -and $currentCacheValue.Value -is [array]) {
                    $PSCmdlet.WriteObject($currentCacheValue.Value, $false)
                    return
                }

                return $currentCacheValue.Value
            }
        }

        $uri = if ($Path -match '^https://') {
            $Path
        }
        elseif ($Path.StartsWith('/')) {
            'https://admin.cloud.microsoft{0}' -f $Path
        }
        else {
            'https://admin.cloud.microsoft/{0}' -f $Path
        }

        try {
            $requestParams = @{
                Uri     = $uri
                Method  = $Method
                Headers = $Headers
            }

            if ($readContext) {
                $requestParams.CacheReadContext = $readContext
            }

            if ($PreserveJsonArray) {
                $requestParams.PreserveJsonArray = $true
            }

            if ($PSBoundParameters.ContainsKey('Body')) {
                $requestParams.Body = $Body
            }

            if ($PSBoundParameters.ContainsKey('ContentType')) {
                $requestParams.ContentType = $ContentType
            }

            $result = Invoke-M365PortalRequest @requestParams
        }
        catch {
            if ($readContext) { Assert-M365CacheReadConnection -Context $readContext }
            throw "$FailurePrefix $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($script:m365SettingsReadbackContext) {
            Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext -Uri $uri
        }
        else {
            Assert-M365CacheReadConnection -Context $readContext
        }
        if ($null -eq $result) {
            return $null
        }

        Set-M365Cache -CacheKey $CacheKey -Value $result -TTLMinutes $CacheMinutes | Out-Null
        if ($PreserveJsonArray -and $result -is [array]) {
            $PSCmdlet.WriteObject($result, $false)
            return
        }

        return $result
    }
}

function Invoke-M365AdminGraphRequest {
    <#
    .SYNOPSIS
        Sends a request through the Microsoft 365 admin center Graph proxy.

    .DESCRIPTION
        Calls the admin.cloud.microsoft fd/msgraph proxy endpoints using the active portal session
        and current cookie-derived headers. For an Enhanced Restore POST to the relative path
        '/beta/$batch' without IncludeAuthorizationHeader, a valid connection tenant GUID supplies
        the anchor mailbox. All other requests use the admin center GraphAT broker, including
        batches with a missing or invalid connection tenant ID.

    .PARAMETER Path
        A Graph-relative path such as '/beta/$batch' or '/v1.0/me'.

    .PARAMETER Uri
        A fully qualified Graph proxy URI.

    .PARAMETER Method
        The HTTP method to use.

    .PARAMETER AdminAppRequest
        Supplies the x-adminapp-request header used by the originating admin page.

    .PARAMETER Headers
        Additional headers to merge with the current request headers.

    .PARAMETER Body
        An optional request body.

    .PARAMETER ContentType
        The request content type to use when a body is provided.

    .PARAMETER IncludeAuthorizationHeader
        Adds the brokered GraphAT token as an Authorization header. The portal proxy requests in the
        HAR are same-origin and do not require this by default, so the switch is off unless needed.

    .PARAMETER CacheReadContext
        Original connection identity for a cached Graph read.

    .PARAMETER GraphScenario
        The scenario value used when requesting the GraphAT token.

    .EXAMPLE
        Invoke-M365AdminGraphRequest -Path '/beta/$batch' -Method Post -AdminAppRequest '/Settings/enhancedRestore' -Body $payload

        Sends a batch request through the admin center Graph proxy.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Path')]
        [string]$Path,

        [Parameter(Mandatory, ParameterSetName = 'Uri')]
        [string]$Uri,

        [ValidateSet('Get', 'Post', 'Put', 'Patch', 'Delete')]
        [string]$Method = 'Get',

        [Parameter(Mandatory)]
        [string]$AdminAppRequest,

        [hashtable]$Headers,

        $Body,

        [string]$ContentType = 'application/json',

        [switch]$IncludeAuthorizationHeader,

        [string]$GraphScenario = 'main',

        [hashtable]$CacheReadContext
    )

    Update-M365PortalConnectionSettings
    if ($CacheReadContext) { Assert-M365CacheReadConnection -Context $CacheReadContext }

    $requestContext = Resolve-M365PortalRequestContext -AdminAppRequest $AdminAppRequest
    $tenantGuid = [guid]::Empty
    if ($PSCmdlet.ParameterSetName -eq 'Path' -and $Path -ceq '/beta/$batch' -and
        $Method -eq 'Post' -and $requestContext -eq 'EnhancedRestore' -and
        -not $IncludeAuthorizationHeader -and $script:m365PortalConnection -and
        [guid]::TryParseExact([string]$script:m365PortalConnection.TenantId, 'D', [ref]$tenantGuid) -and
        $tenantGuid -ne [guid]::Empty) {
        $anchorTenantId = $tenantGuid
    }
    else {
        $graphToken = Get-M365AdminAccessToken -TokenType GraphAT -Scenario $GraphScenario -AdminAppRequest $AdminAppRequest
        $anchorTenantId = $graphToken.TenantId
    }
    $contextHeaders = Get-M365PortalContextHeaders -Context $requestContext

    $requestUri = if ($PSCmdlet.ParameterSetName -eq 'Uri') {
        $Uri
    }
    elseif ($Path -match '^https://') {
        $Path
    }
    elseif ($Path.StartsWith('/fd/msgraph/')) {
        'https://admin.cloud.microsoft{0}' -f $Path
    }
    elseif ($Path.StartsWith('/')) {
        'https://admin.cloud.microsoft/fd/msgraph{0}' -f $Path
    }
    else {
        'https://admin.cloud.microsoft/fd/msgraph/{0}' -f $Path
    }

    $graphHeaders = @{
        'client-request-id'   = [guid]::NewGuid().Guid
        'x-adminapp-request'  = $AdminAppRequest
        'x-ms-mac-hostingapp' = 'M365AdminPortal'
        'x-ms-mac-target-app' = 'Graph'
    }
    if ($anchorTenantId) {
        $graphHeaders['x-anchormailbox'] = 'TID:{0}' -f $anchorTenantId
    }

    if ($IncludeAuthorizationHeader) {
        $graphHeaders['Authorization'] = 'Bearer {0}' -f $graphToken.Token
    }

    $resolvedHeaders = Merge-M365PortalHeaderMap -Maps $script:m365PortalHeaders, $contextHeaders, $graphHeaders, $Headers
    $invokeParams = @{
        Uri         = $requestUri
        Method      = $Method
        WebSession  = $script:m365PortalSession
        Headers     = $resolvedHeaders
        ErrorAction = 'Stop'
    }

    if ($PSBoundParameters.ContainsKey('Body')) {
        if ($Body -is [string]) {
            $invokeParams.ContentType = $ContentType
            $invokeParams.Body = $Body
        }
        else {
            $invokeParams.ContentType = $ContentType
            $invokeParams.Body = ConvertTo-Json -InputObject $Body -Depth 100 -Compress -WarningAction Stop -ErrorAction Stop
        }
    }

    try {
        return Invoke-RestMethod -Debug:$false -Verbose:$false @invokeParams
    }
    catch {
        throw "Graph proxy request failed ($Method). $(Get-M365SafeFailureDetail -ErrorRecord $_)"
    }
}

function Invoke-M365PowerPlatformRead {
    <#
    .SYNOPSIS
        Sends one authenticated read to the Power Platform API.

    .DESCRIPTION
        Sends a GET request or posts an inventory query as compressed JSON. The caller
        builds and validates the endpoint. Redirects and HTTP debug and verbose output
        are disabled. Failures include only the caller's summary and safe error details.

    .PARAMETER Uri
        The endpoint string built by the getter or its validated continuation URI.

    .PARAMETER AccessToken
        The Power Platform bearer token as a SecureString.

    .PARAMETER Query
        The inventory query to serialize and send by POST. Omit this parameter for GET.

    .PARAMETER FailureMessage
        A fixed description of the failed operation without request or response data.

    .EXAMPLE
        Invoke-M365PowerPlatformRead -Uri 'https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01' -AccessToken $powerPlatformToken -FailureMessage 'Failed to list Power Platform environments.'

        Retrieves the first page of environments without following a continuation.

    .OUTPUTS
        Object
        The unmodified response, including a top-level array as a single pipeline object.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    [OutputType([object], [object[]])]
    param (
        # Keep URI conversion inside the protected Invoke-RestMethod call.
        [Parameter(Mandatory)]
        [object]$Uri,

        [Parameter(Mandatory)]
        [securestring]$AccessToken,

        [hashtable]$Query,

        [Parameter(Mandatory)]
        [string]$FailureMessage
    )

    $request = @{
        Uri                = $Uri
        Method             = 'Get'
        Authentication     = 'Bearer'
        Token              = $AccessToken
        MaximumRedirection = 0
        ErrorAction        = 'Stop'
    }

    try {
        if ($PSBoundParameters.ContainsKey('Query')) {
            $request.Method = 'Post'
            $request.ContentType = 'application/json'
            $request.Body = $Query | ConvertTo-Json -Depth 10 -Compress
        }
        $result = Invoke-RestMethod -Debug:$false -Verbose:$false @request
    }
    catch {
        throw "$FailureMessage $(Get-M365SafeFailureDetail -ErrorRecord $_)"
    }

    # Let the getter choose whether to enumerate the response or serialize the whole array.
    return ,$result
}
