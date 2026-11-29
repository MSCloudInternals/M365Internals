function Get-M365AdminAppEnvironmentGroup {
    <#
    .SYNOPSIS
        Retrieves environment groups used for Microsoft 365 app governance.

    .DESCRIPTION
        Reads an environment group or one page of the environment-group collection using the
        Power Platform API. Supply a Power Platform access token obtained for the intended
        tenant. For a subsequent page, supply the response's @odata.nextLink.

    .PARAMETER AccessToken
        The Power Platform API access token as a SecureString.

    .PARAMETER GroupId
        The ID of an environment group to read.

    .PARAMETER NextLink
        The absolute continuation URI from the previous environment-group collection response.

    .PARAMETER Raw
        Returns the Power Platform response as received.

    .PARAMETER RawJson
        Returns the Power Platform response as formatted JSON.

    .EXAMPLE
        Get-M365AdminAppEnvironmentGroup -AccessToken $powerPlatformToken

        Retrieves the first page of environment groups.

    .EXAMPLE
        Get-M365AdminAppEnvironmentGroup -AccessToken $powerPlatformToken -GroupId $groupId

        Retrieves one environment group by ID.

    .OUTPUTS
        Object
        Returns an environment group or a collection response containing a value array.
    #>
    [CmdletBinding(DefaultParameterSetName = 'List', PositionalBinding = $false)]
    param (
        [Parameter(Mandatory)]
        [securestring]$AccessToken,

        [Parameter(Mandatory, ParameterSetName = 'GetById')]
        [ValidateScript({ $_ -ne [guid]::Empty })]
        [guid]$GroupId,

        [Parameter(Mandatory, ParameterSetName = 'NextPage')]
        [uri]$NextLink,

        [switch]$Raw,

        [switch]$RawJson
    )

    process {
        $collectionPath = '/environmentmanagement/environmentGroups'
        $endpoint = "https://api.powerplatform.com${collectionPath}?api-version=2024-10-01"
        if ($PSCmdlet.ParameterSetName -eq 'GetById') {
            $endpoint = "https://api.powerplatform.com$collectionPath/${GroupId}?api-version=2024-10-01"
        }
        elseif ($PSCmdlet.ParameterSetName -eq 'NextPage') {
            if (-not $NextLink.IsAbsoluteUri -or $NextLink.Scheme -ne 'https' -or
                $NextLink.DnsSafeHost -ne 'api.powerplatform.com' -or $NextLink.Port -ne 443 -or
                $NextLink.UserInfo -or $NextLink.Fragment -or $NextLink.AbsolutePath -ne $collectionPath) {
                throw 'NextLink must use HTTPS and the Power Platform environment-group collection endpoint.'
            }
            $endpoint = $NextLink
        }

        try {
            $result = Invoke-RestMethod -Uri $endpoint -Method Get -Authentication Bearer -Token $AccessToken -MaximumRedirection 0 -ErrorAction Stop -Debug:$false -Verbose:$false
        }
        catch {
            throw "Failed to retrieve Power Platform environment groups. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.AppEnvironmentGroup'
    }
}
