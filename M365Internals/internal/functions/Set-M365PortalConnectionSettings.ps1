function Set-M365PortalConnectionSettings {
    <#
    .SYNOPSIS
        Creates M365 admin portal connection settings from a web session.

    .DESCRIPTION
        Validates that a web session contains the cookie set required by admin.cloud.microsoft,
        composes the default request headers used by the portal, optionally validates the session
        against the portal bootstrap endpoints, and stores the session for later requests.

    .PARAMETER WebSession
        The authenticated web session to register for portal requests.

    .PARAMETER AuthSource
        A short label describing how the session was obtained.

    .PARAMETER AuthFlow
        A short label describing the higher-level authentication flow that established the session.

    .PARAMETER RetainedProfilePath
        Optional path to the browser profile retained for this connection.

    .PARAMETER UserAgent
        The user agent to set on the session when provided.

    .PARAMETER SkipValidation
        Skips optional probes. An expected tenant still requires fresh shell evidence.

    .PARAMETER SkipBootstrap
        Suppresses cookie-recovery bootstrap requests during a guarded session refresh.

    .PARAMETER ExpectedTenantId
        Resource tenant GUID that must match fresh portal shell evidence before publication.

    .PARAMETER ResetWebSession
        Requires the candidate to validate against the active tenant before publication.

    .PARAMETER RequestHeadersOnly
        Prepare headers for a single request without validating or committing a connection.

    .EXAMPLE
        Set-M365PortalConnectionSettings -WebSession $session -AuthSource 'PortalCookies'

        Registers an authenticated admin portal session created from browser cookies.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'ConnectionSettings is singular by design')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates session state only for the current PowerShell session')]
    [CmdletBinding()]
    [OutputType([hashtable], [psobject])]
    param (
        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession,

        [string]$AuthSource = 'PortalCookies',

        [string]$AuthFlow,

        [string]$RetainedProfilePath,

        [string]$UserAgent,

        [switch]$SkipValidation,

        [switch]$SkipBootstrap,

        [string]$ExpectedTenantId,

        [switch]$ResetWebSession,

        [switch]$RequestHeadersOnly
    )

    function Get-PortalCookieValue {
        param (
            [Parameter(Mandatory)]
            [string]$Name
        )

        foreach ($cookieUri in @('https://admin.cloud.microsoft/', 'https://admin.cloud.microsoft/adminportal')) {
            $portalCookies = $WebSession.Cookies.GetCookies($cookieUri)
            $cookie = $portalCookies | Where-Object Name -eq $Name | Select-Object -First 1
            if ($cookie) {
                return $cookie.Value
            }
        }
    }

    function Sync-PortalCookieValues {
        foreach ($cookieName in @('RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie', 's.AjaxSessionKey', 's.SessID', 's.UserTenantId', 's.userid', 'x-portal-routekey', 'UserLoginRef')) {
            $cookieValues[$cookieName] = Get-PortalCookieValue -Name $cookieName
        }
    }

    function Assert-RequiredPortalCookies {
        $missingCookies = @($requiredCookieNames | Where-Object { [string]::IsNullOrWhiteSpace($cookieValues[$_]) })
        if ($missingCookies.Count -gt 0) {
            throw "The web session is missing required admin.cloud.microsoft cookies: $($missingCookies -join ', ')."
        }
    }

    function Get-PortalAuthenticationState {
        # Ask CookieContainer which scopes actually apply to the HTTPS admin origin.
        # Looking up only the root misses cookies sent first on deeper API paths.
        $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $null = $paths.Add('/')
        foreach ($cookie in $WebSession.Cookies.GetAllCookies()) {
            if ($cookie.Expired -or ($cookie.Name -notin $requiredCookieNames -and $cookie.Name -notin 's.UserTenantId', 's.userid')) {
                continue
            }
            $scope = $cookie.Path.Trim('"')
            if ($scope.StartsWith('/')) { $null = $paths.Add($scope) }
        }

        $auth = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        $account = $null
        $tenantConflict = $false
        foreach ($path in $paths) {
            foreach ($cookie in $WebSession.Cookies.GetCookies("https://admin.cloud.microsoft$path")) {
                if ($cookie.Name -in $requiredCookieNames) {
                    if ($requireTenant -and -not [string]::Equals($cookie.Value, $cookieValues[$cookie.Name], [StringComparison]::Ordinal)) {
                        throw 'Portal authentication cookies conflict across request paths. Reconnect and retry.'
                    }
                    $key = "$($cookie.Domain)`n$($cookie.Path)`n$($cookie.Name)"
                    $auth[$key] = $cookie.Value
                }
                elseif ($requireTenant -and $cookie.Name -eq 's.UserTenantId') {
                    # A scoped GUID can contradict the shell. Metadata alone never proves a tenant.
                    if ((Test-IsGuidValue -Value $cookie.Value) -and [guid]$cookie.Value -ne [guid]$expectedTenant) {
                        $tenantConflict = $true
                    }
                }
                elseif ($requireTenant -and $cookie.Name -eq 's.userid') {
                    $username = Resolve-UsernameFromCookieValue -Value $cookie.Value
                    if ($account -and $username -and $account -ne $username) {
                        throw 'The active account changed across portal request paths.'
                    }
                    if ($username) { $account = $username }
                }
            }
        }
        return @{ Auth = $auth; Account = $account; TenantConflict = $tenantConflict }
    }

    function Assert-PortalAuthenticationState {
        $currentState = Get-PortalAuthenticationState
        if ($shellAuthState.TenantConflict -or $currentState.TenantConflict) {
            throw 'Unable to verify the active tenant during connection validation. A tenant cookie conflicts with the requested tenant.'
        }
        if ($currentState.Account -ne $shellAuthState.Account) {
            throw 'The active account changed during connection validation.'
        }
        $changed = $currentState.Auth.Count -ne $shellAuthState.Auth.Count
        foreach ($key in $shellAuthState.Auth.Keys) {
            if (-not [string]::Equals($currentState.Auth[$key], $shellAuthState.Auth[$key], [StringComparison]::Ordinal)) {
                $changed = $true
                break
            }
        }
        if ($changed) {
            throw 'Portal authentication cookies changed during validation. Reconnect and retry.'
        }
    }

    function Update-PortalHeaderState {
        if ([string]::IsNullOrWhiteSpace($cookieValues['s.AjaxSessionKey'])) {
            $null = $candidateHeaders.Remove('AjaxSessionKey')
        }
        else {
            $candidateHeaders['AjaxSessionKey'] = $cookieValues['s.AjaxSessionKey']
        }

        if ([string]::IsNullOrWhiteSpace($cookieValues['x-portal-routekey'])) {
            $null = $candidateHeaders.Remove('x-portal-routekey')
        }
        else {
            $candidateHeaders['x-portal-routekey'] = $cookieValues['x-portal-routekey']
        }
    }

    function Resolve-TenantIdFromContent {
        param (
            [string]$Content
        )

        if ([string]::IsNullOrWhiteSpace($Content)) {
            return $null
        }

        foreach ($pattern in @(
            'O365\.TID=\\"(?<value>[0-9a-fA-F-]{36})\\"',
            'O365\.TID="(?<value>[0-9a-fA-F-]{36})"',
            '\\"TID\\":\\"(?<value>[0-9a-fA-F-]{36})\\"',
            '"TID":"(?<value>[0-9a-fA-F-]{36})"'
        )) {
            foreach ($match in [regex]::Matches($Content, $pattern)) {
                if (Test-IsGuidValue -Value $match.Groups['value'].Value) {
                    return $match.Groups['value'].Value
                }
            }
        }

        return $null
    }

    function Resolve-UsernameFromCookieValue {
        param (
            [string]$Value
        )

        if ([string]::IsNullOrWhiteSpace($Value)) {
            return $null
        }

        try {
            return [uri]::UnescapeDataString(($Value -replace '\+', ' '))
        }
        catch {
            return $Value
        }
    }

    function Test-IsGuidValue {
        param (
            [Parameter(Mandatory)]
            [AllowEmptyString()]
            [string]$Value
        )

        if ([string]::IsNullOrWhiteSpace($Value)) {
            return $false
        }

        $tenantGuid = [guid]::Empty
        return [guid]::TryParseExact($Value, 'D', [ref]$tenantGuid) -and $tenantGuid -ne [guid]::Empty
    }

    function Get-BootstrapFailureDetails {
        $bootstrapState = $WebSession.M365PortalBootstrapState
        if (-not $bootstrapState) {
            return ''
        }

        if ($bootstrapState.PSObject.Properties['LogClientAttempted'] -and $bootstrapState.LogClientAttempted -and
            $bootstrapState.PSObject.Properties['LogClientSucceeded'] -and -not $bootstrapState.LogClientSucceeded -and
            -not [string]::IsNullOrWhiteSpace([string]$bootstrapState.LogClientError)) {
            return " The preceding logclient bootstrap request also failed: $($bootstrapState.LogClientError)"
        }

        if ($bootstrapState.PSObject.Properties['AjaxSessionKeyPresent'] -and -not $bootstrapState.AjaxSessionKeyPresent) {
            return ' The bootstrap retry did not have an s.AjaxSessionKey cookie to replay the expected follow-up requests.'
        }

        return ''
    }

    function Invoke-ValidatedBootstrapProbe {
        param (
            [Parameter(Mandatory)]
            [string]$ProbeName,

            [Parameter(Mandatory)]
            [string]$Path,

            [hashtable]$Headers,

            [switch]$RetryOnHtmlShell
        )

        $attempt = 0

        while ($true) {
            $attempt++
            $response = Invoke-M365PortalRequest -Path $Path -Headers $Headers -WebSession $WebSession -ValidationHeaders $candidateHeaders -RawResponse -SkipConnectionRefresh -SkipAutoHeal

            if (-not (Test-M365PortalUnexpectedHtmlShell -Content $response.Content)) {
                return $response
            }

            if ($RetryOnHtmlShell -and $attempt -lt 2) {
                Write-Verbose "The $ProbeName validation probe returned the admin portal HTML shell. Replaying the post-landing bootstrap and retrying once."

                try {
                    $null = Invoke-M365PortalPostLandingBootstrap -WebSession $WebSession -UserAgent $UserAgent
                }
                catch {
                    Write-Verbose "The retry bootstrap attempt after the $ProbeName HTML shell did not complete successfully: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                }

                Sync-PortalCookieValues
                if (-not [string]::IsNullOrWhiteSpace($cookieValues['x-portal-routekey'])) {
                    $candidateHeaders['x-portal-routekey'] = $cookieValues['x-portal-routekey']
                }

                continue
            }

            throw ("Connected to admin.cloud.microsoft, but the {0} validation probe returned the admin portal HTML error shell instead of bootstrap data.{1}" -f $ProbeName, (Get-BootstrapFailureDetails))
        }
    }

    $requiredCookieNames = 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie'
    $cookieValues = @{}
    Sync-PortalCookieValues

    Assert-RequiredPortalCookies

    $previousSession = $script:m365PortalSession
    $previousConnection = $script:m365PortalConnection
    $isCurrentSessionRefresh = [object]::ReferenceEquals($WebSession, $previousSession)
    $expectedTenant = $ExpectedTenantId
    $expectedUsername = $null
    if ($ResetWebSession) {
        $expectedTenant = [string]$previousConnection.TenantId
        $expectedUsername = $script:m365PortalAccountHint
        if ($SkipValidation -or $isCurrentSessionRefresh -or -not $previousSession -or
            -not (Test-IsGuidValue -Value $expectedTenant)) {
            throw 'Reset requires an independent session and a known active tenant. Run Connect-M365Portal again.'
        }
    }
    $requireTenant = -not [string]::IsNullOrEmpty($expectedTenant)
    if ($requireTenant -and -not (Test-IsGuidValue -Value $expectedTenant)) {
        throw 'Specify a nonempty resource tenant GUID.'
    }
    if ($null -ne $previousSession -and (
            ($isCurrentSessionRefresh -and (-not $SkipValidation -or $requireTenant)) -or
            (-not $isCurrentSessionRefresh -and (
                    [object]::ReferenceEquals($WebSession.Cookies, $previousSession.Cookies) -or
                    [object]::ReferenceEquals($WebSession.Headers, $previousSession.Headers)
                ))
        )) {
        throw 'The candidate shares state with the active Microsoft 365 portal connection. Use an independent web session to reconnect.'
    }
    if ($UserAgent) {
        $WebSession.UserAgent = $UserAgent
    }

    $tokenRefreshSatisfiedUntilUtc = if ($WebSession.PSObject.Properties['M365TokenRefreshSatisfiedUntilUtc']) {
        $WebSession.M365TokenRefreshSatisfiedUntilUtc
    }
    elseif ($isCurrentSessionRefresh -and $previousConnection -and $previousConnection.PSObject.Properties['TokenRefreshSatisfiedUntilUtc']) {
        $previousConnection.TokenRefreshSatisfiedUntilUtc
    }
    else {
        $null
    }
    $tokenMetadata = if ($WebSession.PSObject.Properties['M365TokenMetadata']) {
        $WebSession.M365TokenMetadata
    }
    elseif ($isCurrentSessionRefresh -and $previousConnection -and $previousConnection.PSObject.Properties['TokenMetadata']) {
        $previousConnection.TokenMetadata
    }
    else {
        $null
    }

    $candidateHeaders = @{
        Accept         = 'application/json, text/plain, */*'
    }
    Update-PortalHeaderState

    if (-not $SkipBootstrap -and (
        [string]::IsNullOrWhiteSpace($cookieValues['s.AjaxSessionKey']) -or
        $cookieValues['UserLoginRef'] -ne '%2Fhomepage' -or
        [string]::IsNullOrWhiteSpace($cookieValues['s.UserTenantId']) -or
        [string]::IsNullOrWhiteSpace($cookieValues['x-portal-routekey'])
    )) {
        try {
            $null = Invoke-M365PortalPostLandingBootstrap -WebSession $WebSession -UserAgent $UserAgent
        }
        catch {
            Write-Verbose "The first optional post-landing bootstrap attempt did not complete successfully: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        Sync-PortalCookieValues
        Update-PortalHeaderState
    }

    if (-not $SkipBootstrap -and (
        [string]::IsNullOrWhiteSpace($cookieValues['s.AjaxSessionKey']) -or
        [string]::IsNullOrWhiteSpace($cookieValues['s.UserTenantId'])
    )) {
        try {
            $null = Invoke-M365PortalPostLandingBootstrap -WebSession $WebSession -UserAgent $UserAgent
        }
        catch {
            Write-Verbose "The second optional post-landing bootstrap attempt did not complete successfully: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        Sync-PortalCookieValues
        Update-PortalHeaderState

        try {
            if ([string]::IsNullOrWhiteSpace($cookieValues['s.UserTenantId'])) {
                $null = Invoke-WebRequest -Debug:$false -Verbose:$false -MaximumRedirection 20 -ErrorAction Stop -WebSession $WebSession -Method Get -Uri 'https://admin.cloud.microsoft/admin/api/tenant/datalocationandcommitments' -Headers (Get-M365PortalContextHeaders -Context DataLocation -AjaxSessionKey $candidateHeaders['AjaxSessionKey']) -UserAgent $UserAgent
            }
        }
        catch {
            Write-Verbose "The optional data-location bootstrap validation request did not complete successfully: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ([string]::IsNullOrWhiteSpace((Get-PortalCookieValue -Name 's.UserTenantId'))) {
            try {
                $null = Invoke-WebRequest -Debug:$false -Verbose:$false -MaximumRedirection 20 -ErrorAction Stop -WebSession $WebSession -Method Get -Uri 'https://admin.cloud.microsoft/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' -Headers (Get-M365PortalContextHeaders -Context Homepage -AjaxSessionKey $candidateHeaders['AjaxSessionKey']) -UserAgent $UserAgent
            }
            catch {
                Write-Verbose "The optional ClassicModernAdminDataStream validation request did not complete successfully: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
            }
        }

        Sync-PortalCookieValues
        Update-PortalHeaderState
    }

    # Scoped requests share cookie checks and bootstrap, but never enter connection validation or publication.
    if ($RequestHeadersOnly) {
        return $candidateHeaders
    }

    $validationResults = New-Object System.Collections.Generic.List[object]
    $shellInfoContent = $null
    $resolvedTenantId = if (Test-IsGuidValue -Value $cookieValues['s.UserTenantId']) {
        $cookieValues['s.UserTenantId']
    }
    elseif ($isCurrentSessionRefresh -and $previousConnection -and (Test-IsGuidValue -Value $previousConnection.TenantId)) {
        $previousConnection.TenantId
    }
    else {
        $null
    }
    if (-not $SkipValidation) {
        $classicModernResponse = Invoke-ValidatedBootstrapProbe -ProbeName 'ClassicModernAdminDataStream' -Path '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' -Headers (Get-M365PortalContextHeaders -Context Homepage) -RetryOnHtmlShell
        # Bootstrap text can contain unrelated TIDs. Only use this fallback for initial discovery.
        if (-not $requireTenant -and [string]::IsNullOrWhiteSpace($resolvedTenantId)) {
            $resolvedTenantId = Resolve-TenantIdFromContent -Content $classicModernResponse.Content
        }

        Sync-PortalCookieValues
        if ([string]::IsNullOrWhiteSpace($resolvedTenantId) -and (Test-IsGuidValue -Value $cookieValues['s.UserTenantId'])) {
            $resolvedTenantId = $cookieValues['s.UserTenantId']
        }

        Update-PortalHeaderState

        $validationResults.Add([pscustomobject]@{
            Name       = 'ClassicModernAdminDataStream'
            Path       = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'
            StatusCode = [int]$classicModernResponse.StatusCode
        })
    }

    # A requested tenant is a publication constraint, even when optional probes are skipped.
    $shellAuthState = $null
    if (-not $SkipValidation -or $requireTenant) {
        Assert-RequiredPortalCookies
        $shellAuthState = Get-PortalAuthenticationState
        try {
            $shellInfoResponse = Invoke-ValidatedBootstrapProbe -ProbeName 'ShellInfo' -Path '/admin/api/coordinatedbootstrap/shellinfo' -Headers (Get-M365PortalContextHeaders -Context Homepage) -RetryOnHtmlShell
            if (-not $requireTenant -and [string]::IsNullOrWhiteSpace($resolvedTenantId)) {
                $resolvedTenantId = Resolve-TenantIdFromContent -Content $shellInfoResponse.Content
            }
            $validationResults.Add([pscustomobject]@{
                Name       = 'ShellInfo'
                Path       = '/admin/api/coordinatedbootstrap/shellinfo'
                StatusCode = [int]$shellInfoResponse.StatusCode
            })

            # Match Invoke-M365PortalRequest's JSON handling when seeding the cache.
            if ($shellInfoResponse.StatusCode -eq 200 -and $shellInfoResponse.Headers -and $shellInfoResponse.Headers['Content-Type'] -match 'json') {
                $shellInfoContent = $shellInfoResponse.Content
            }
        }
        catch {
            $validationResults.Add([pscustomobject]@{
                Name       = 'ShellInfo'
                Path       = '/admin/api/coordinatedbootstrap/shellinfo'
                StatusCode = $null
                Error      = Get-M365SafeFailureDetail -ErrorRecord $_
            })
        }

        Assert-PortalAuthenticationState
    }

    if (-not $SkipValidation) {
        foreach ($validationProbe in @(
            @{ Name = 'Navigation'; Path = '/admin/api/navigation' },
            @{ Name = 'FeatureAll'; Path = '/admin/api/features/all' }
        )) {
            try {
                $probeResponse = Invoke-M365PortalRequest -Path $validationProbe.Path -WebSession $WebSession -ValidationHeaders $candidateHeaders -RawResponse -SkipConnectionRefresh -SkipAutoHeal
                $validationResults.Add([pscustomobject]@{
                    Name       = $validationProbe.Name
                    Path       = $validationProbe.Path
                    StatusCode = [int]$probeResponse.StatusCode
                })
            }
            catch {
                $validationResults.Add([pscustomobject]@{
                    Name       = $validationProbe.Name
                    Path       = $validationProbe.Path
                    StatusCode = $null
                    Error      = Get-M365SafeFailureDetail -ErrorRecord $_
                })
            }
            Assert-PortalAuthenticationState
        }

        if (-not $requireTenant -and [string]::IsNullOrWhiteSpace($resolvedTenantId)) {
            throw 'Connected to admin.cloud.microsoft, but failed to resolve the active tenant ID from the validated portal bootstrap responses.'
        }
    }

    Sync-PortalCookieValues
    Update-PortalHeaderState
    if ([string]::IsNullOrWhiteSpace($resolvedTenantId)) {
        if (Test-IsGuidValue -Value $cookieValues['s.UserTenantId']) {
            $resolvedTenantId = $cookieValues['s.UserTenantId']
        }
        elseif ($isCurrentSessionRefresh -and $previousConnection -and (Test-IsGuidValue -Value $previousConnection.TenantId)) {
            $resolvedTenantId = $previousConnection.TenantId
        }
    }

    $resolvedAuthFlow = if (-not [string]::IsNullOrWhiteSpace($AuthFlow)) {
        $AuthFlow
    }
    elseif ($isCurrentSessionRefresh -and $previousConnection -and $previousConnection.PSObject.Properties['AuthFlow'] -and -not [string]::IsNullOrWhiteSpace([string]$previousConnection.AuthFlow)) {
        [string]$previousConnection.AuthFlow
    }
    else {
        $AuthSource
    }

    $resolvedUsername = Resolve-UsernameFromCookieValue -Value $cookieValues['s.userid']

    $shellIdentity = $null
    if ($shellInfoContent -and ($requireTenant -or ($resolvedUsername -and $resolvedUsername -notlike '*@*'))) {
        try {
            $shell = ConvertFrom-Json -InputObject $shellInfoContent -NoEnumerate -Depth 30 -ErrorAction Stop
            if ($shell.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
                $shellIdentity = Get-M365PortalShellIdentity -Shell $shell
            }
        }
        catch {
            if ($requireTenant) { throw 'Unable to verify the portal shell during connection validation.' }
        }
    }
    if ($requireTenant) {
        # Require the fresh, structured shell tenant even when the stream and cookies agree.
        if ($shellIdentity.TID -isnot [string] -or -not (Test-IsGuidValue -Value $shellIdentity.TID) -or
            [guid]$shellIdentity.TID -ne [guid]$expectedTenant -or
            ($ResetWebSession -and $previousConnection.TenantId -ne $expectedTenant)) {
            throw 'Unable to verify the active tenant during connection validation.'
        }

        # As in discovery and refresh, opaque cookie values and the empty GUID are not tenant IDs.
        foreach ($tenantHint in @($resolvedTenantId, $cookieValues['s.UserTenantId'])) {
            if ((Test-IsGuidValue -Value $tenantHint) -and [guid]$tenantHint -ne [guid]$expectedTenant) {
                throw 'Unable to verify the active tenant during connection validation. A tenant cookie conflicts with the portal shell.'
            }
        }
        $resolvedTenantId = $expectedTenant
        if (($expectedUsername -and $resolvedUsername -ne $expectedUsername) -or
            ($shellAuthState.Account -like '*@*' -and $shellIdentity.UPN -and $shellIdentity.UPN -ne $shellAuthState.Account)) {
            throw 'The active account changed during connection validation.'
        }
    }

    $connection = [System.Management.Automation.PSObject]::new()
    $connectedAt = if ($isCurrentSessionRefresh -and $previousConnection -and $previousConnection.PSObject.Properties['ConnectedAt']) {
        $previousConnection.ConnectedAt
    }
    else {
        Get-Date
    }
    $connection | Add-Member -NotePropertyName PortalHost -NotePropertyValue 'admin.cloud.microsoft'
    $connection | Add-Member -NotePropertyName TenantId -NotePropertyValue $resolvedTenantId
    # A display name must never replace the original account hint in reset checks.
    $displayUsername = $resolvedUsername
    if ($resolvedUsername -and $resolvedUsername -notlike '*@*') {
        if ($isCurrentSessionRefresh -and $previousConnection -and
            $resolvedUsername -ceq $script:m365PortalAccountHint -and $resolvedTenantId -eq $previousConnection.TenantId) {
            $displayUsername = $previousConnection.Username
        }
        elseif ($shellIdentity.TID -is [string] -and (Test-IsGuidValue -Value $shellIdentity.TID) -and
            $shellIdentity.TID -eq $resolvedTenantId -and $shellIdentity.UPN -is [string] -and
            $shellIdentity.UPN -match '\A[^@\s\p{Cc}]+@[^@\s\p{Cc}]+\z') {
            $displayUsername = $shellIdentity.UPN
        }
    }
    $connection | Add-Member -NotePropertyName Username -NotePropertyValue $displayUsername
    $connection | Add-Member -NotePropertyName UserId -NotePropertyValue $displayUsername
    $connection | Add-Member -NotePropertyName SessionId -NotePropertyValue $cookieValues['s.SessID']
    $connection | Add-Member -NotePropertyName RouteKeyPresent -NotePropertyValue (-not [string]::IsNullOrWhiteSpace($cookieValues['x-portal-routekey']))
    $connection | Add-Member -NotePropertyName Source -NotePropertyValue $AuthSource
    $connection | Add-Member -NotePropertyName AuthFlow -NotePropertyValue $resolvedAuthFlow
    $connection | Add-Member -NotePropertyName ConnectedAt -NotePropertyValue $connectedAt
    $connection | Add-Member -NotePropertyName RefreshedAt -NotePropertyValue (Get-Date)
    $connection | Add-Member -NotePropertyName Validated -NotePropertyValue (-not $SkipValidation)
    $connection | Add-Member -NotePropertyName Validation -NotePropertyValue ([object[]]$validationResults.ToArray())
    $connection | Add-Member -NotePropertyName TokenRefreshSatisfiedUntilUtc -NotePropertyValue $tokenRefreshSatisfiedUntilUtc -Force
    $null = Set-M365PortalConnectionFreshness -Connection $connection -TokenMetadata $tokenMetadata
    $connection.PSObject.TypeNames.Insert(0, 'M365Portal.Connection')

    # Recheck at the publication boundary, including candidates that skipped optional probes.
    if ($null -ne $shellAuthState) {
        Assert-PortalAuthenticationState
    }
    Sync-PortalCookieValues
    Assert-RequiredPortalCookies
    if (-not [object]::ReferenceEquals($previousSession, $script:m365PortalSession) -or
        -not [object]::ReferenceEquals($previousConnection, $script:m365PortalConnection)) {
        throw 'The active Microsoft 365 portal connection changed during validation. Run Connect-M365Portal again.'
    }
    if ($isCurrentSessionRefresh -and -not $PSBoundParameters.ContainsKey('RetainedProfilePath') -and
        $previousConnection -and $previousConnection.PSObject.Properties['AuthFlow'] -and
        $previousConnection.AuthFlow -eq $resolvedAuthFlow) {
        $RetainedProfilePath = $script:m365PortalRetainedProfilePath
    }
    $script:m365PortalRetainedProfilePath = $RetainedProfilePath
    $script:m365PortalSession = $WebSession
    $script:m365PortalHeaders = $candidateHeaders
    $script:m365PortalAccountHint = $resolvedUsername
    $script:m365PortalConnection = $connection
    if (-not $isCurrentSessionRefresh) {
        $script:m365PortalConnectionGeneration = [guid]::NewGuid()
        Clear-M365Cache -All
    }
    if (-not [string]::IsNullOrWhiteSpace($shellInfoContent)) {
        try {
            $shellInfo = ConvertFrom-Json -InputObject $shellInfoContent -Depth 20 -ErrorAction Stop
            $null = Set-M365Cache -CacheKey 'ShellInfo' -Value $shellInfo -TenantId $resolvedTenantId -ErrorAction Stop
        }
        catch {
            Write-Verbose 'The validated shell information could not be cached.'
        }
    }
    $connection
}
