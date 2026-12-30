function Get-M365AdminAccessToken {
    <#
    .SYNOPSIS
        Retrieves an access token issued by the Microsoft 365 admin center.

    .DESCRIPTION
        Calls the admin center token broker endpoint at /admin/api/users/getuseraccesstoken using
        the active portal session. The response currently returns a JSON string containing a raw JWT.
        Tokens are cached by token type and scenario until shortly before expiration.

    .PARAMETER TokenType
        The token type requested from the admin center broker.

    .PARAMETER Scenario
        An optional scenario value sent to the broker endpoint.

    .PARAMETER ReadFromCache
        Requests that the admin center broker reuse its own cached token when supported.

    .PARAMETER AdminAppRequest
        Supplies the x-adminapp-request header used by the originating settings page.

    .PARAMETER Force
        Bypasses the local M365Internals cache and requests a fresh token object.

    .EXAMPLE
        Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -AdminAppRequest '/Settings/enhancedRestore'

        Retrieves a Graph access token from the admin center token broker.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('BusinessStoreAT', 'GraphAT', 'SharePoint')]
        [string]$TokenType,

        [string]$Scenario,

        [switch]$ReadFromCache,

        [string]$AdminAppRequest = '/homepage',

        [switch]$Force
    )

    $readContext = Initialize-M365CacheReadContext

    $cacheKey = if ([string]::IsNullOrWhiteSpace($Scenario)) {
        'M365AdminAccessToken:{0}' -f $TokenType
    }
    else {
        'M365AdminAccessToken:{0}:{1}' -f $TokenType, $Scenario
    }

    $cacheExpiryBufferMinutes = 5
    $currentCacheValue = Get-M365Cache -CacheKey $cacheKey -ErrorAction SilentlyContinue
    if (-not $Force -and $currentCacheValue) {
        $now = (Get-Date).ToUniversalTime()
        $cachedExpiresOn = if ($null -ne $currentCacheValue.Value) {
            $currentCacheValue.Value.PSObject.Properties['ExpiresOn']?.Value
        }
        # The store uses a relative lifetime. Recheck the absolute cutoff after copying.
        if ($currentCacheValue.NotValidAfter -gt $now -and
            (!$cachedExpiresOn -or $cachedExpiresOn.ToUniversalTime().AddMinutes(-$cacheExpiryBufferMinutes) -gt $now)) {
            Write-Verbose "Using cached admin $TokenType token."
            return $currentCacheValue.Value
        }
    }
    elseif ($Force) {
        Write-Verbose 'Force parameter specified, bypassing cache'
        Clear-M365Cache -CacheKey $cacheKey
    }

    $queryParameters = [System.Collections.Generic.List[string]]::new()
    $queryParameters.Add('tokenType={0}' -f [System.Uri]::EscapeDataString($TokenType))
    if ($ReadFromCache) {
        $queryParameters.Add('readFromCache=true')
    }
    if (-not [string]::IsNullOrWhiteSpace($Scenario)) {
        $queryParameters.Add('scenario={0}' -f [System.Uri]::EscapeDataString($Scenario))
    }

    $uri = 'https://admin.cloud.microsoft/admin/api/users/getuseraccesstoken?{0}' -f ($queryParameters -join '&')
    $requestContext = Resolve-M365PortalRequestContext -AdminAppRequest $AdminAppRequest
    $contextHeaders = Get-M365PortalContextHeaders -Context $requestContext
    $brokerHeaders = @{
        'x-adminapp-request'  = $AdminAppRequest
        'x-ms-mac-hostingapp' = 'M365AdminPortal'
        'x-ms-mac-target-app' = 'MAC'
    }
    $resolvedHeaders = Merge-M365PortalHeaderMap -Maps $script:m365PortalHeaders, $contextHeaders, $brokerHeaders

    try {
        $rawToken = Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $uri -Method Get -ContentType 'application/json' -WebSession $script:m365PortalSession -Headers $resolvedHeaders -ErrorAction Stop
    }
    catch {
        Assert-M365CacheReadConnection -Context $readContext
        throw "Failed to retrieve M365 admin access token '$TokenType': $(Get-M365SafeFailureDetail -ErrorRecord $_)"
    }

    Assert-M365CacheReadConnection -Context $readContext
    $token = [string]$rawToken
    if ([string]::IsNullOrWhiteSpace($token)) {
        throw "The M365 admin access token endpoint returned an empty token for '$TokenType'."
    }

    $tokenMetadata = Get-M365JwtTokenMetadata -Token $token -Source "AdminAccessToken:$TokenType" -IncludeClaims
    $storedTokenMetadata = if ($tokenMetadata) {
        $tokenMetadata | Select-Object Source, ExpiresOnUtc, FreshUntilUtc, IssuedAtUtc, NotBeforeUtc, TenantId, Audience, Subject, Username
    }
    else {
        $null
    }
    $claims = if ($tokenMetadata) { $tokenMetadata.Claims } else { $null }
    if ($tokenMetadata) {
        $expiresOn = $tokenMetadata.ExpiresOnUtc
    }
    else {
        $expiresOn = (Get-Date).ToUniversalTime().AddMinutes(45).ToLocalTime()
        if ($token.Contains('.')) {
            Write-Verbose "Unable to parse claims for $TokenType token. Falling back to a conservative cache TTL."
        }
    }

    $result = [pscustomobject]@{
        TokenType = $TokenType
        Scenario  = $Scenario
        Token     = $token
        ExpiresOn = $expiresOn
        Audience  = if ($claims) { $claims.aud } else { $null }
        TenantId  = if ($claims) { $claims.tid } else { $null }
        Scope     = if ($claims) { $claims.scp } else { $null }
        Claims    = $claims
    }
    $result.PSObject.TypeNames.Insert(0, 'M365Portal.AccessToken')

    Assert-M365CacheReadConnection -Context $readContext
    if ($storedTokenMetadata) {
        $script:m365PortalSession | Add-Member -NotePropertyName M365TokenMetadata -NotePropertyValue $storedTokenMetadata -Force
        $script:m365PortalSession | Add-Member -NotePropertyName M365TokenRefreshSatisfiedUntilUtc -NotePropertyValue $null -Force
        if ($script:m365PortalConnection) {
            $script:m365PortalConnection | Add-Member -NotePropertyName TokenRefreshSatisfiedUntilUtc -NotePropertyValue $null -Force
            $null = Set-M365PortalConnectionFreshness -Connection $script:m365PortalConnection -TokenMetadata $storedTokenMetadata
        }
    }

    $cacheDeadlineUtc = $expiresOn.ToUniversalTime().AddMinutes(-$cacheExpiryBufferMinutes)
    $ttlMinutes = [Math]::Floor(($cacheDeadlineUtc - (Get-Date).ToUniversalTime()).TotalMinutes)
    Assert-M365CacheReadConnection -Context $readContext
    if ($ttlMinutes -ge 1) {
        Set-M365Cache -CacheKey $cacheKey -Value $result -BrokerTTLMinutes $ttlMinutes | Out-Null
    }
    # The freshly retrieved response is returned even if its expiry precludes caching.
    return $result
}
