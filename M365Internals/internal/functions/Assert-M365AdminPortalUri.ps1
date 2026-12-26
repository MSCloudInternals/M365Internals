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
