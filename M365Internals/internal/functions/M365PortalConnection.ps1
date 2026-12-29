$script:m365PortalConnectionGeneration = [guid]::Empty

function Assert-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Checks that the active portal connection has not been replaced since preflight.

    .DESCRIPTION
        Throws if the connection generation or the supplied tenant identifier has changed.

    .PARAMETER Generation
        Generation identifier captured during preflight.

    .PARAMETER TenantId
        Optional tenant identifier captured during preflight.

    .EXAMPLE
        Assert-M365PortalConnectionGeneration -Generation $sampleGeneration
    #>
    [CmdletBinding()]
    param (
        [guid]$Generation,

        [string]$TenantId
    )

    if (-not (Test-M365PortalConnectionGeneration @PSBoundParameters)) {
        throw 'The Microsoft 365 admin portal connection changed. Start a new invocation before updating settings.'
    }
}

function Test-M365PortalConnectionGeneration {
    <#
    .SYNOPSIS
        Tests whether the active portal connection still matches a captured identity.

    .DESCRIPTION
        Returns true when the captured identity still matches
        and any supplied request paths pass the tenant checks.

    .PARAMETER Generation
        Captured connection generation identifier.

    .PARAMETER TenantId
        Expected tenant identifier, if supplied.

    .PARAMETER RequestPath
        Optional relative paths to check for tenant conflicts.

    .EXAMPLE
        Test-M365PortalConnectionGeneration -Generation $sampleGeneration
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [guid]$Generation,

        [string]$TenantId,

        [string[]]$RequestPath
    )

    if ($Generation -eq [guid]::Empty -or $Generation -ne $script:m365PortalConnectionGeneration -or
        ($PSBoundParameters.ContainsKey('TenantId') -and $TenantId -ne $script:m365PortalConnection.TenantId)) {
        return $false
    }

    foreach ($path in $RequestPath) {
        if (-not $script:m365PortalSession -or
            (Test-M365PortalRequestTenantConflict -CookieContainer $script:m365PortalSession.Cookies -Uri "https://admin.cloud.microsoft$path" -TenantId $TenantId)) {
            return $false
        }
    }

    return $true
}

function Test-M365PortalRequestTenantConflict {
    <#
    .SYNOPSIS
        Tests for a conflicting tenant cookie in the effective scope of a portal request.

    .DESCRIPTION
        Returns true if any cookie applicable to the request identifies a different tenant.

    .PARAMETER CookieContainer
        Collection to check for applicable cookies.

    .PARAMETER Uri
        Request URI that determines which cookies apply.

    .PARAMETER TenantId
        Expected tenant identifier.

    .EXAMPLE
        Test-M365PortalRequestTenantConflict -CookieContainer $sampleCookies -Uri $sampleUri -TenantId $sampleTenantId
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [Parameter(Mandatory)]
        [System.Net.CookieContainer]$CookieContainer,

        [Parameter(Mandatory)]
        [uri]$Uri,

        [Parameter(Mandatory)]
        [string]$TenantId
    )

    foreach ($cookie in $CookieContainer.GetCookies($Uri)) {
        if (Test-M365PortalTenantCookieConflict -Cookie $cookie -TenantId $TenantId) {
            return $true
        }
    }

    return $false
}

function Test-M365PortalTenantCookieConflict {
    <#
    .SYNOPSIS
        Tests whether a portal tenant cookie identifies a different tenant.

    .DESCRIPTION
        Returns true only when the tenant cookie contains a valid, nonempty GUID
        that differs from the expected tenant.

    .PARAMETER Cookie
        Individual cookie to check.

    .PARAMETER TenantId
        Expected tenant identifier.

    .EXAMPLE
        Test-M365PortalTenantCookieConflict -Cookie $sampleCookie -TenantId $sampleTenantId
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param (
        [Parameter(Mandatory)]
        [System.Net.Cookie]$Cookie,

        [Parameter(Mandatory)]
        [string]$TenantId
    )

    # Sessions identified by bootstrap can have an opaque tenant cookie.
    $cookieTenant = [guid]::Empty
    return $Cookie.Name -eq 's.UserTenantId' -and
        [guid]::TryParseExact(($Cookie.Value -replace '^"([^"]*)"$', '$1'), 'D', [ref]$cookieTenant) -and
        $cookieTenant -ne [guid]::Empty -and
        $cookieTenant.ToString('D') -ne $TenantId
}

function Test-M365PortalConnectionNeedsRefresh {
    <#
    .SYNOPSIS
        Determines whether the current portal connection should be refreshed.

    .DESCRIPTION
        Evaluates token freshness hints and required portal headers to decide whether the stored
        Microsoft 365 admin portal session should be refreshed before issuing a request.

    .PARAMETER Connection
        The current portal connection object.

    .PARAMETER Headers
        The current portal request headers.

    .EXAMPLE
        Test-M365PortalConnectionNeedsRefresh -Connection $script:m365PortalConnection -Headers $script:m365PortalHeaders

        Returns True when the connection appears stale and should be refreshed.

    .OUTPUTS
        Boolean
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        $Connection,

        [hashtable]$Headers
    )

    if (-not $Connection) {
        return $false
    }

    if ($Connection.PSObject.Properties['TokenRefreshRecommended'] -and $Connection.TokenRefreshRecommended) {
        return $true
    }

    if (-not $Headers -or $Headers.Count -eq 0) {
        return $true
    }

    foreach ($requiredHeader in @('AjaxSessionKey', 'x-portal-routekey')) {
        if (-not $Headers.ContainsKey($requiredHeader) -or [string]::IsNullOrWhiteSpace([string]$Headers[$requiredHeader])) {
            return $true
        }
    }

    return $false
}

function Test-M365PortalUnexpectedHtmlShell {
    <#
    .SYNOPSIS
        Detects unexpected admin portal HTML shell responses.

    .DESCRIPTION
        Distinguishes between expected bootstrap HTML payloads and the generic admin portal shell
        that indicates the request should be retried after rebuilding session state.

    .PARAMETER Content
        The response content to inspect.

    .EXAMPLE
        Test-M365PortalUnexpectedHtmlShell -Content $response.Content

        Returns True when the response content looks like the generic portal shell instead of bootstrap data.

    .OUTPUTS
        Boolean
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [string]$Content
    )

    if ([string]::IsNullOrWhiteSpace($Content)) {
        return $false
    }

    $trimmedContent = $Content.TrimStart()
    if (-not $trimmedContent.StartsWith('<')) {
        return $false
    }

    if ($Content -match 'O365\.TID=' -or
        $Content -match '\$Config\s*=\s*\{' -or
        $Content -match '"TID"\s*:\s*"?[0-9a-fA-F-]{36}') {
        return $false
    }

    return $true
}

function Update-M365PortalConnectionSettings {
    <#
    .SYNOPSIS
        Refreshes the stored Microsoft 365 admin portal connection settings.

    .DESCRIPTION
        Re-reads the current admin.cloud.microsoft cookies from the active web session and updates
        the script-scoped portal headers. This keeps request headers such as AjaxSessionKey and
        x-portal-routekey aligned with the current session without re-running the validation probes.

    .PARAMETER SkipBootstrap
        Suppresses optional bootstrap requests during the refresh.

    .EXAMPLE
        Update-M365PortalConnectionSettings

        Refreshes the current admin portal session headers from the stored web session.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'ConnectionSettings is singular by design')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates only the current PowerShell session state')]
    [CmdletBinding()]
    param (
        [switch]$SkipBootstrap
    )

    if (-not $script:m365PortalSession) {
        throw 'No Microsoft 365 admin portal session is available. Run Connect-M365Portal first.'
    }

    $authSource = if ($script:m365PortalConnection -and $script:m365PortalConnection.Source) {
        $script:m365PortalConnection.Source
    }
    else {
        'WebSession'
    }

    $authFlow = if ($script:m365PortalConnection -and $script:m365PortalConnection.PSObject.Properties['AuthFlow']) {
        $script:m365PortalConnection.AuthFlow
    }
    else {
        $null
    }

    $null = Set-M365PortalConnectionSettings -WebSession $script:m365PortalSession -AuthSource $authSource -AuthFlow $authFlow -UserAgent $script:m365PortalSession.UserAgent -SkipValidation -SkipBootstrap:$SkipBootstrap
}

function Set-M365PortalConnectionFreshness {
    <#
    .SYNOPSIS
        Projects token freshness metadata onto a portal connection object.

    .DESCRIPTION
        Copies derived token lifetime information onto the in-memory Microsoft 365 admin portal
        connection object so later request helpers can decide when a refresh is recommended.

    .PARAMETER Connection
        The portal connection object to update.

    .PARAMETER TokenMetadata
        Optional token metadata to apply. When omitted, existing connection token metadata is reused.

    .EXAMPLE
        Set-M365PortalConnectionFreshness -Connection $connection -TokenMetadata $tokenMetadata

        Adds normalized token freshness fields to the supplied connection object.

    .OUTPUTS
        Object
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates only the in-memory connection object with derived freshness metadata.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Connection,

        [pscustomobject]$TokenMetadata
    )

    if (-not $Connection) {
        return $null
    }

    $effectiveTokenMetadata = if ($TokenMetadata) {
        $TokenMetadata
    }
    elseif ($Connection.PSObject.Properties['TokenMetadata']) {
        $Connection.TokenMetadata
    }
    else {
        $null
    }
    if ($effectiveTokenMetadata) {
        $effectiveTokenMetadata = [pscustomobject]@{
            Source       = $effectiveTokenMetadata.Source
            ExpiresOnUtc = $effectiveTokenMetadata.ExpiresOnUtc
            FreshUntilUtc = $effectiveTokenMetadata.FreshUntilUtc
            IssuedAtUtc  = $effectiveTokenMetadata.IssuedAtUtc
            NotBeforeUtc = $effectiveTokenMetadata.NotBeforeUtc
            TenantId     = $effectiveTokenMetadata.TenantId
            Audience     = $effectiveTokenMetadata.Audience
            Subject      = $effectiveTokenMetadata.Subject
            Username     = $effectiveTokenMetadata.Username
        }
    }

    $utcNow = [datetime]::UtcNow
    $tokenExpiresOnUtc = if ($effectiveTokenMetadata) { $effectiveTokenMetadata.ExpiresOnUtc } else { $null }
    $tokenFreshUntilUtc = if ($effectiveTokenMetadata) { $effectiveTokenMetadata.FreshUntilUtc } else { $null }
    $tokenRefreshSatisfiedUntilUtc = if ($Connection.PSObject.Properties['TokenRefreshSatisfiedUntilUtc']) {
        $Connection.TokenRefreshSatisfiedUntilUtc
    }
    else {
        $null
    }
    $tokenExpiresInMinutes = if ($tokenExpiresOnUtc) {
        [math]::Floor(($tokenExpiresOnUtc - $utcNow).TotalMinutes)
    }
    else {
        $null
    }
    $tokenIsFresh = if ($tokenFreshUntilUtc) {
        $tokenFreshUntilUtc -gt $utcNow
    }
    else {
        $null
    }
    $tokenRefreshRecommended = [bool](
        $tokenFreshUntilUtc -and
        $tokenFreshUntilUtc -le $utcNow -and
        (
            -not $tokenRefreshSatisfiedUntilUtc -or
            $tokenRefreshSatisfiedUntilUtc -lt $tokenFreshUntilUtc
        )
    )

    $Connection | Add-Member -NotePropertyName TokenMetadata -NotePropertyValue $effectiveTokenMetadata -Force
    $Connection | Add-Member -NotePropertyName TokenFreshnessSource -NotePropertyValue $(if ($effectiveTokenMetadata) { $effectiveTokenMetadata.Source } else { $null }) -Force
    $Connection | Add-Member -NotePropertyName TokenExpiresOnUtc -NotePropertyValue $tokenExpiresOnUtc -Force
    $Connection | Add-Member -NotePropertyName TokenFreshUntilUtc -NotePropertyValue $tokenFreshUntilUtc -Force
    $Connection | Add-Member -NotePropertyName TokenExpiresInMinutes -NotePropertyValue $tokenExpiresInMinutes -Force
    $Connection | Add-Member -NotePropertyName TokenIssuedAtUtc -NotePropertyValue $(if ($effectiveTokenMetadata) { $effectiveTokenMetadata.IssuedAtUtc } else { $null }) -Force
    $Connection | Add-Member -NotePropertyName TokenAudience -NotePropertyValue $(if ($effectiveTokenMetadata) { $effectiveTokenMetadata.Audience } else { $null }) -Force
    $Connection | Add-Member -NotePropertyName TokenFresh -NotePropertyValue $tokenIsFresh -Force
    $Connection | Add-Member -NotePropertyName TokenRefreshSatisfiedUntilUtc -NotePropertyValue $tokenRefreshSatisfiedUntilUtc -Force
    $Connection | Add-Member -NotePropertyName TokenRefreshRecommended -NotePropertyValue $tokenRefreshRecommended -Force

    return $Connection
}

function Get-M365PortalTenantId {
    <#
    .SYNOPSIS
        Resolves the active Microsoft 365 admin portal tenant ID.

    .DESCRIPTION
        Ensures the current portal connection settings are refreshed and returns the tenant ID
        associated with the active admin.cloud.microsoft session.

    .EXAMPLE
        Get-M365PortalTenantId

        Returns the tenant ID for the current portal connection.

    .OUTPUTS
        String
        Returns the resolved tenant ID.
    #>
    [CmdletBinding()]
    param ()

    process {
        if ($script:m365SettingsReadbackContext) {
            Assert-M365AdminSettingsReadback -Context $script:m365SettingsReadbackContext
            return $script:m365SettingsReadbackContext.TenantId
        }

        $null = Initialize-M365CacheReadContext

        if (-not $script:m365PortalConnection -or [string]::IsNullOrWhiteSpace($script:m365PortalConnection.TenantId)) {
            throw 'No active Microsoft 365 admin portal tenant ID is available. Connect with Connect-M365Portal first.'
        }

        $script:m365PortalConnection.TenantId
    }
}

function Get-M365PortalShellIdentity {
    <#
    .SYNOPSIS
        Reads identity evidence from the portal shell's nested JSON objects.

    .DESCRIPTION
        Returns the nested client data object when both JSON layers are valid.
        Missing or malformed data yields no identity.

    .PARAMETER Shell
        Parsed shell response containing the navigation data.

    .EXAMPLE
        Get-M365PortalShellIdentity -Shell $sampleShell
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        $Shell
    )

    try {
        if ($Shell.shellInfo.navBarJson -is [string]) {
            $navigation = ConvertFrom-Json -InputObject $Shell.shellInfo.navBarJson -NoEnumerate -Depth 30 -ErrorAction Stop
            if ($navigation.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject] -and
                $navigation.ClientData -is [string]) {
                $client = ConvertFrom-Json -InputObject $navigation.ClientData -NoEnumerate -Depth 30 -ErrorAction Stop
                if ($client.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
                    return $client
                }
            }
        }
    }
    catch {
        # Malformed evidence cannot corroborate the session.
        return $null
    }
}

function Copy-M365PortalWebSession {
    <#
    .SYNOPSIS
        Creates an independent working copy of a portal web session.

    .DESCRIPTION
        Returns a separate object with independent cookies and headers for internal processing.

    .PARAMETER WebSession
        Source object to copy.

    .EXAMPLE
        $copy = Copy-M365PortalWebSession -WebSession $sampleSession
    #>
    [CmdletBinding()]
    [OutputType([Microsoft.PowerShell.Commands.WebRequestSession])]
    param (
        [Parameter(Mandatory)]
        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession
    )

    $sourceCookies = $WebSession.Cookies
    $cookies = $sourceCookies.GetAllCookies()

    Add-Type -AssemblyName System.Runtime.Serialization
    $serializer = [System.Runtime.Serialization.DataContractSerializer]::new([System.Net.Cookie])
    $cookieCopy = [System.Net.CookieContainer]::new($sourceCookies.Capacity, $sourceCookies.PerDomainCapacity, $sourceCookies.MaxCookieSize)
    foreach ($cookie in $cookies) {
        $stream = [System.IO.MemoryStream]::new()
        try {
            $serializer.WriteObject($stream, $cookie)
            $stream.Position = 0
            $cookieCopy.Add([System.Net.Cookie]$serializer.ReadObject($stream))
        }
        finally {
            $stream.Dispose()
        }
    }

    $copy = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
    $copy.Cookies = $cookieCopy
    foreach ($propertyName in @('Credentials', 'Proxy', 'UseDefaultCredentials', 'UserAgent', 'MaximumRedirection', 'MaximumRetryCount', 'RetryIntervalInSeconds')) {
        if ($WebSession.PSObject.Properties[$propertyName] -and $copy.PSObject.Properties[$propertyName]) {
            $copy.$propertyName = $WebSession.$propertyName
        }
    }
    foreach ($header in $WebSession.Headers.GetEnumerator()) {
        $copy.Headers[$header.Key] = $header.Value
    }
    if ($WebSession.Certificates) {
        $copy.Certificates = [System.Security.Cryptography.X509Certificates.X509CertificateCollection]::new()
        $copy.Certificates.AddRange($WebSession.Certificates)
    }
    foreach ($property in @($WebSession.PSObject.Properties | Where-Object MemberType -eq NoteProperty)) {
        $copy | Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value -Force
    }

    return $copy
}
