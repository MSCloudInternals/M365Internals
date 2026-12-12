function Test-M365PortalIdentity {
    <#
    .SYNOPSIS
        Checks the identity of the active Microsoft 365 admin portal session.

    .DESCRIPTION
        Compares the current-user principal and active tenant with the authenticated
        admin shell identity on the same web session. Returns only verdicts.
        Missing or unavailable evidence produces Unknown. Conflicting IDs produce Mismatch.

    .PARAMETER ExpectedPrincipalId
        The expected admin account object ID in the resource tenant. A corroborated
        account with a different ID produces Mismatch.

    .PARAMETER ExpectedTenantId
        The expected resource tenant ID. A corroborated tenant with a different ID
        produces Mismatch.

    .EXAMPLE
        Test-M365PortalIdentity

        Checks the account and resource tenant on the active admin portal connection.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param (
        [Parameter()]
        [ValidateScript({ $_ -ne [guid]::Empty })]
        [guid]$ExpectedPrincipalId,

        [Parameter()]
        [ValidateScript({ $_ -ne [guid]::Empty })]
        [guid]$ExpectedTenantId
    )

    $session = $script:m365PortalSession
    $connection = $script:m365PortalConnection
    $verdicts = [ordered]@{
        Connected = $null -ne $session -and $null -ne $connection
        AccountVerification = 'Unknown'
        ResourceTenantVerification = 'Unknown'
    }
    if (-not $verdicts.Connected) {
        return [pscustomobject]$verdicts
    }
    $tenantRoute = [string]$connection.TenantId
    $tenantId = [guid]::Empty
    $hasTenant = [guid]::TryParse($tenantRoute, [ref]$tenantId) -and $tenantId -ne [guid]::Empty

    function Assert-ActiveSession {
        if (-not [object]::ReferenceEquals($session, $script:m365PortalSession) -or
            -not [object]::ReferenceEquals($connection, $script:m365PortalConnection) -or
            [string]$connection.TenantId -ne $tenantRoute) {
            $ErrorActionPreference = 'Stop'
            throw 'The active Microsoft 365 portal connection changed during identity verification.'
        }
    }

    $portalRequest = @{
        WebSession = $session
        Headers = Get-M365PortalContextHeaders -Context Homepage
        SkipConnectionRefresh = $true
        SkipAutoHeal = $true
        Debug = $false
        Verbose = $false
        ErrorAction = 'Stop'
    }
    $portalPrincipal = [guid]::Empty
    try {
        $currentUser = Invoke-M365PortalRequest -Path '/admin/api/users/currentUser' @portalRequest
        $null = [guid]::TryParse([string]$currentUser.UserInfo.ObjectId, [ref]$portalPrincipal)
    }
    catch { Assert-ActiveSession }
    Assert-ActiveSession

    if ($portalPrincipal -eq [guid]::Empty -and -not $hasTenant) {
        return [pscustomobject]$verdicts
    }

    $shellClient = $null
    try {
        $shell = Invoke-M365PortalRequest -Path '/admin/api/coordinatedbootstrap/shellinfo' @portalRequest
        if ($shell.shellInfo.navBarJson -is [string]) {
            $navigation = ConvertFrom-Json -InputObject $shell.shellInfo.navBarJson -NoEnumerate -Depth 30 -ErrorAction Stop
            if ($navigation.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject] -and
                $navigation.ClientData -is [string]) {
                $shellClient = ConvertFrom-Json -InputObject $navigation.ClientData -NoEnumerate -Depth 30 -ErrorAction Stop
            }
        }
    }
    catch { Assert-ActiveSession }

    Assert-ActiveSession
    if ($shellClient.PSObject.BaseObject -isnot [System.Management.Automation.PSCustomObject]) {
        return [pscustomobject]$verdicts
    }
    $shellPrincipal = [guid]::Empty
    if ($portalPrincipal -ne [guid]::Empty -and
        [guid]::TryParse([string]$shellClient.UID, [ref]$shellPrincipal) -and $shellPrincipal -ne [guid]::Empty) {
        $upnMatches = -not $currentUser.UserInfo.UserPrincipalName -or -not $shellClient.UPN -or
            $currentUser.UserInfo.UserPrincipalName -eq $shellClient.UPN
        $expectedPrincipalMatches = -not $PSBoundParameters.ContainsKey('ExpectedPrincipalId') -or $portalPrincipal -eq $ExpectedPrincipalId
        $verdicts.AccountVerification = if ($portalPrincipal -eq $shellPrincipal -and $upnMatches -and $expectedPrincipalMatches) { 'Verified' } else { 'Mismatch' }
    }
    $shellTenant = [guid]::Empty
    if ($hasTenant -and [guid]::TryParse([string]$shellClient.TID, [ref]$shellTenant) -and $shellTenant -ne [guid]::Empty) {
        $expectedTenantMatches = -not $PSBoundParameters.ContainsKey('ExpectedTenantId') -or $tenantId -eq $ExpectedTenantId
        $verdicts.ResourceTenantVerification = if ($tenantId -eq $shellTenant -and $expectedTenantMatches) { 'Verified' } else { 'Mismatch' }
    }
    return [pscustomobject]$verdicts
}
