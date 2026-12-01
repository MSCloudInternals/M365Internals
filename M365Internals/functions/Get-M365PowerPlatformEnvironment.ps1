function Get-M365PowerPlatformEnvironment {
    <#
    .SYNOPSIS
        Lists Power Platform environments available to the authenticated user.

    .DESCRIPTION
        Reads one page from the public Power Platform List Environments For User preview
        API using version 2024-10-01. Supply a token for the intended tenant and the
        https://api.powerplatform.com/.default scope. The service enforces caller access.
        The response preserves the value array and any opaque @odata.nextlink metadata.
        Each invocation makes one GET request and returns the continuation as data only.

    .PARAMETER AccessToken
        The Power Platform API access token as a SecureString.

    .PARAMETER Top
        The maximum number of environments to return. The service default applies when omitted.

    .PARAMETER Skip
        The number of environments to skip. The service default applies when omitted.

    .PARAMETER Raw
        Returns the unmodified Power Platform response object.

    .PARAMETER RawJson
        Returns the Power Platform response as formatted JSON.

    .EXAMPLE
        Get-M365PowerPlatformEnvironment -AccessToken $powerPlatformToken

        Returns one page of environments available to the authenticated user.

    .EXAMPLE
        Get-M365PowerPlatformEnvironment -AccessToken $powerPlatformToken -Top 10 -Skip 0 -RawJson

        Returns the requested page as JSON, including any continuation metadata.

    .OUTPUTS
        M365PowerPlatform.EnvironmentList
        Returns the response envelope with a value array and optional @odata.nextlink.

    .LINK
        https://learn.microsoft.com/en-us/rest/api/power-platform/environmentmanagement/environments/list-environments-for-user
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Mandatory)]
        [securestring]$AccessToken,

        [ValidateRange(0, [int]::MaxValue)]
        [int]$Top,

        [ValidateRange(0, [int]::MaxValue)]
        [int]$Skip,

        [switch]$Raw,

        [switch]$RawJson
    )

    process {
        $endpoint = 'https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01'
        if ($PSBoundParameters.ContainsKey('Top')) {
            $endpoint += '&$top=' + $Top.ToString([cultureinfo]::InvariantCulture)
        }
        if ($PSBoundParameters.ContainsKey('Skip')) {
            $endpoint += '&$skip=' + $Skip.ToString([cultureinfo]::InvariantCulture)
        }

        try {
            $result = Invoke-RestMethod -Uri $endpoint -Method Get -Authentication Bearer -Token $AccessToken -MaximumRedirection 0 -ErrorAction Stop -Debug:$false -Verbose:$false
        }
        catch {
            throw "Failed to list Power Platform environments. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365PowerPlatform.EnvironmentList'
    }
}
