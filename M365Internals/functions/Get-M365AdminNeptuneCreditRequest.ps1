function Get-M365AdminNeptuneCreditRequest {
    <#
    .SYNOPSIS
        Retrieves Neptune licensing credit requests.

    .DESCRIPTION
        Reads the credit-request collection from the Microsoft 365 admin center Billing and licenses API.
        The exact Copilot page association is unverified.
        The server interprets the service and state filter strings.

    .PARAMETER Service
        The service filter sent to the portal.

    .PARAMETER States
        The state filter string sent to the portal.

    .PARAMETER IncludeCount
        Requests the aggregate count. Use -IncludeCount:$false to send an explicit false value.

    .PARAMETER Top
        The maximum number of records to request.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the portal response envelope.

    .PARAMETER RawJson
        Returns the portal response envelope as formatted JSON.

    .EXAMPLE
        Get-M365AdminNeptuneCreditRequest -IncludeCount -Top 25

        Requests up to 25 credit requests and the aggregate count.

    .OUTPUTS
        Object
        Returns the response envelope with a value array and the count when supplied by the portal.
    #>
    [CmdletBinding()]
    param (
        [ValidateNotNullOrWhiteSpace()]
        [string]$Service,

        [ValidateNotNullOrWhiteSpace()]
        [string]$States,

        [switch]$IncludeCount,

        [ValidateRange('Positive')]
        [int]$Top,

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $query = @(
            if ($PSBoundParameters.ContainsKey('IncludeCount')) {
                'includeCount={0}' -f $IncludeCount.IsPresent.ToString().ToLowerInvariant()
            }
            if ($PSBoundParameters.ContainsKey('Service')) {
                'service={0}' -f [uri]::EscapeDataString($Service)
            }
            if ($PSBoundParameters.ContainsKey('States')) {
                'states={0}' -f [uri]::EscapeDataString($States)
            }
            if ($PSBoundParameters.ContainsKey('Top')) {
                'top={0}' -f $Top.ToString([cultureinfo]::InvariantCulture)
            }
        )

        $path = '/admin/api/neptunelicensing/creditrequests'
        if ($query.Count -gt 0) {
            $path = Add-M365UriQueryString -Uri $path -Parameters $query
        }

        # The cache treats keys as case-insensitive, so encode the case-sensitive request bytes as hex.
        $encodedPath = [Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($path))
        $result = Get-M365AdminPortalData -Path $path -CacheKey "M365AdminNeptuneCreditRequest:$encodedPath" -Method Get -Force:$Force
        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.NeptuneCreditRequest'
    }
}
