function Get-M365McpPortalContext {
    <#
    .SYNOPSIS
        Captures the portal context for an internal MCP consistency check.

    .DESCRIPTION
        Returns a context for comparing state across a worker read.
        Returns nothing if required state is missing.

    .EXAMPLE
        $context = Get-M365McpPortalContext
    #>
    if ($null -eq $script:m365PortalSession -or $null -eq $script:m365PortalConnection) {
        return
    }

    $cookieUris = @(
        'https://admin.cloud.microsoft/adminportal'
        'https://admin.cloud.microsoft/admin/api/users/currentUser'
        'https://admin.cloud.microsoft/admin/api/coordinatedbootstrap/shellinfo'
        'https://admin.cloud.microsoft/admin/api/Domains/List'
    )
    $cookieNames = @('RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie')
    $authValues = foreach ($cookieUri in $cookieUris) {
        $cookies = $script:m365PortalSession.Cookies.GetCookies([uri]$cookieUri)
        foreach ($cookieName in $cookieNames) {
            $value = $cookies[$cookieName].Value
            if ([string]::IsNullOrWhiteSpace($value)) {
                return
            }
            $value
        }
    }

    @{
        Session = $script:m365PortalSession
        Revision = $null
        Tenant = [string]$script:m365PortalConnection.TenantId
        Fingerprint = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [Text.Encoding]::UTF8.GetBytes(($authValues -join [char]0))
            ))
    }
}
