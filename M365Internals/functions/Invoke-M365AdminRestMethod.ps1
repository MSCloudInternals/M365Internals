function Invoke-M365AdminRestMethod {
    <#
    .SYNOPSIS
        Invokes a REST API call to the Microsoft 365 admin center.

    .DESCRIPTION
        Executes REST API requests against admin.cloud.microsoft by using the active portal
        session or a request-specific web session. The cmdlet reads the selected cookie jar so headers
        such as AjaxSessionKey and x-portal-routekey stay in sync with the session.
        Requests use the HTTPS admin.cloud.microsoft origin. Reads may follow up to five
        redirects within that origin. Writes make one attempt and report an unconfirmed
        outcome if a redirect or transport failure prevents confirmation.

    .PARAMETER Uri
        The fully qualified HTTPS request URI on admin.cloud.microsoft.

    .PARAMETER Path
        The portal-relative path to call, such as '/admin/api/coordinatedbootstrap/shellinfo'.

    .PARAMETER Method
        The HTTP method to use for the request. Defaults to 'Get'.

    .PARAMETER ContentType
        The content type to use for the request. Defaults to 'application/json'.

    .PARAMETER WebSession
        Defaults to the active portal session. An alternate session applies only to this request.
        Use Connect-M365Portal -WebSession to change the active connection.

    .PARAMETER Headers
        Additional headers to merge with the selected session headers.

    .PARAMETER Body
        The request body, if applicable.

    .PARAMETER ExpectedConnection
        For full-document settings writes on the active session, supplies the original Generation and TenantId.
        Stops before dispatch if either changes, an applicable tenant cookie conflicts, or the JSON
        body exceeds depth 100. Guarded writes use an independent snapshot of the session.

    .EXAMPLE
        Invoke-M365AdminRestMethod -Path '/admin/api/coordinatedbootstrap/shellinfo'

        Makes a GET request to the shell info endpoint by using the active admin portal session.

    .EXAMPLE
        Invoke-M365AdminRestMethod -Uri 'https://admin.cloud.microsoft/adminportal/home/ClassicModernAdminDataStream' -Headers @{ 'x-adminapp-request' = '/homepage' }

        Makes a GET request to a fully qualified admin portal endpoint with an additional header.

    .EXAMPLE
        Invoke-M365AdminRestMethod -Path '/admin/api/example' -Method Post -Body @{ enabled = $true }

        Makes a POST request and serializes the body as JSON.

    .OUTPUTS
        Object
        Returns the parsed response object from the admin center endpoint.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Path')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Uri')]
        [string]$Uri,

        [Parameter(Mandatory, ParameterSetName = 'Path')]
        [string]$Path,

        [ValidateSet('Get', 'Post', 'Put', 'Patch', 'Delete')]
        [string]$Method = 'Get',

        [string]$ContentType = 'application/json',

        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession = $script:m365PortalSession,

        [hashtable]$Headers,

        $Body,

        [ValidateNotNull()]
        [hashtable]$ExpectedConnection
    )

    begin {
        $requestUri = if ($PSCmdlet.ParameterSetName -eq 'Uri') {
            $Uri
        }
        elseif ($Path.StartsWith('/')) {
            'https://admin.cloud.microsoft{0}' -f $Path
        }
        else {
            'https://admin.cloud.microsoft/{0}' -f $Path
        }
        Assert-M365AdminPortalUri -Uri $requestUri

        $guardConnection = [bool]$ExpectedConnection
        if ($guardConnection) {
            if (-not [object]::ReferenceEquals($WebSession, $script:m365PortalSession)) {
                throw 'Guarded settings writes require the active Microsoft 365 admin portal session.'
            }
            $expectedGeneration = [guid]$ExpectedConnection.Generation
            $expectedTenantId = [string]$ExpectedConnection.TenantId
        }

        if (-not $WebSession) {
            throw 'No Microsoft 365 admin portal session is available. Run Connect-M365Portal first or provide -WebSession.'
        }

        if ([object]::ReferenceEquals($WebSession, $script:m365PortalSession)) {
            Update-M365PortalConnectionSettings
            $resolvedHeaders = $script:m365PortalHeaders.Clone()
        }
        else {
            $resolvedHeaders = Set-M365PortalConnectionSettings -WebSession $WebSession -UserAgent $WebSession.UserAgent -RequestHeadersOnly
        }
    }

    process {
        if ($Headers) {
            foreach ($headerEntry in @($Headers.GetEnumerator())) {
                $resolvedHeaders[$headerEntry.Key] = $headerEntry.Value
            }
        }

        $resolvedContentType = if ($PSBoundParameters.ContainsKey('ContentType')) {
            $ContentType
        }
        elseif ($PSBoundParameters.ContainsKey('Body')) {
            'application/json'
        }

        $invokeParams = @{
            Uri         = $requestUri
            Method      = $Method
            Headers     = $resolvedHeaders
            MaximumRedirection = 0
            ErrorAction = 'Stop'
        }

        if (-not [string]::IsNullOrWhiteSpace($resolvedContentType)) {
            $invokeParams.ContentType = $resolvedContentType
        }

        if ($PSBoundParameters.ContainsKey('Body')) {
            if (($Body -isnot [string]) -and $resolvedContentType -match 'json') {
                if ($guardConnection) {
                    $invokeParams.Body = ConvertTo-Json -InputObject $Body -Depth 100 -WarningAction Stop -ErrorAction Stop
                }
                else {
                    $invokeParams.Body = ConvertTo-Json -InputObject $Body -Depth 10
                }
            }
            else {
                $invokeParams.Body = $Body
            }
        }

        $isWrite = $Method -ne 'Get'
        $writeSession = if ($guardConnection -and $isWrite) {
            # Validate the same independent cookie jar that transport will use.
            Copy-M365PortalWebSession -WebSession $WebSession -ErrorAction Stop
        }
        $dispatchSession = if ($writeSession) { $writeSession } else { $WebSession }
        $invokeParams.WebSession = $dispatchSession
        $previousMaximumRedirection = $dispatchSession.MaximumRedirection
        $previousMaximumRetryCount = $dispatchSession.MaximumRetryCount
        try {
            if ($isWrite) {
                # PowerShell applies only positive retry counts to an existing session.
                $invokeParams.MaximumRetryCount = 0
                $dispatchSession.MaximumRetryCount = 0
            }

            $redirectCount = 0
            while ($true) {
                # Check after refresh and serialization, outside the transport failure handler.
                if ($guardConnection) {
                    Assert-M365PortalConnectionGeneration -Generation $expectedGeneration -TenantId $expectedTenantId
                }
                if ($writeSession) {
                    if (-not [object]::ReferenceEquals($WebSession, $script:m365PortalSession)) {
                        throw 'The Microsoft 365 admin portal connection changed. Start a new invocation before updating settings.'
                    }

                    foreach ($cookie in $writeSession.Cookies.GetCookies([uri]$invokeParams.Uri)) {
                        # Missing and opaque tenant cookies are valid in sessions identified by bootstrap.
                        $cookieTenant = [guid]::Empty
                        if ($cookie.Name -eq 's.UserTenantId' -and
                            [guid]::TryParseExact($cookie.Value, 'D', [ref]$cookieTenant) -and
                            $cookieTenant -ne [guid]::Empty -and
                            $cookieTenant.ToString('D') -ne $expectedTenantId) {
                            throw 'The Microsoft 365 admin portal connection changed. A request tenant cookie conflicts with the settings baseline. Start a new invocation before updating settings.'
                        }
                    }
                }
                try {
                    return Invoke-RestMethod -Debug:$false -Verbose:$false @invokeParams
                }
                catch {
                    $responseProperty = $_.Exception.PSObject.Properties['Response']
                    $response = if ($responseProperty) { $responseProperty.Value }
                    $statusCode = if ($response) {
                        [int]$response.StatusCode
                    }
                    elseif ($_.Exception -is [System.Net.Http.HttpRequestException]) {
                        [int]$_.Exception.StatusCode
                    }
                    else {
                        0
                    }

                    if (-not $isWrite -and $response -and $statusCode -in @(301, 302, 303, 307, 308)) {
                        if ($redirectCount -ge 5) {
                            throw 'The admin read exceeded the maximum of five redirects.'
                        }
                        $location = if ($response.Headers -is [System.Net.Http.Headers.HttpResponseHeaders]) {
                            $response.Headers.Location
                        }
                        else {
                            $response.Headers['Location']
                        }
                        if (-not $location) {
                            throw 'The admin read received a redirect without a Location header.'
                        }
                        $nextUri = $null
                        if (-not [uri]::TryCreate([uri]$invokeParams.Uri, [string]$location, [ref]$nextUri)) {
                            throw 'The admin read received an invalid redirect Location.'
                        }

                        Assert-M365AdminPortalUri -Uri $nextUri.AbsoluteUri
                        $invokeParams.Uri = $nextUri.AbsoluteUri
                        $redirectCount++
                        continue
                    }

                    $detail = Get-M365SafeFailureDetail -ErrorRecord $_ -HttpStatusCode $statusCode
                    if ($isWrite -and ($statusCode -lt 400 -or $statusCode -eq 408 -or $statusCode -ge 500)) {
                        throw "Failed to invoke M365 REST method ($Method). The write outcome is unconfirmed. $detail"
                    }
                    throw "Failed to invoke M365 REST method ($Method). $detail"
                }
            }
        }
        finally {
            if ($writeSession) {
                $writeSession.Dispose()
            }
            else {
                $WebSession.MaximumRedirection = $previousMaximumRedirection
                if ($isWrite) {
                    $WebSession.MaximumRetryCount = $previousMaximumRetryCount
                }
            }
        }
    }
}
