function Get-M365AdminNavigation {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center navigation data.

    .DESCRIPTION
        Reads primary navigation by default. The primary and asynchronous endpoints
        have separate cache entries.

    .PARAMETER Async
        Selects the asynchronous navigation endpoint. The command waits for its response.

    .PARAMETER Force
        Refreshes only the selected navigation cache entry.

    .PARAMETER Raw
        Returns the raw navigation payload.

    .PARAMETER RawJson
        Returns the raw navigation payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminNavigation

        Retrieves the primary admin center navigation payload.

    .EXAMPLE
        Get-M365AdminNavigation -Async

        Retrieves the asynchronous navigation payload.

    .OUTPUTS
        System.Object
        The default result has type name M365Admin.Navigation.Primary or
        M365Admin.Navigation.Async and includes the original payload in RawData.
        Raw returns the payload without the result metadata.

        System.String
        RawJson serializes the payload and takes precedence over Raw.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Default')]
    [OutputType([object], [string])]
    param (
        [Parameter(ParameterSetName = 'Async')]
        [switch]$Async,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $cacheKey = if ($Async) { 'M365AdminNavigation:Async' } else { 'M365AdminNavigation' }
        $path = if ($Async) {
            '/admin/api/navigation/async'
        }
        else {
            '/admin/api/navigation'
        }

        $itemName = if ($Async) { 'Async' } else { 'Primary' }
        $rawResult = Get-M365AdminPortalData -Path $path -CacheKey $cacheKey -Force:$Force
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.Navigation.{0}" -f $itemName) -Category 'Navigation' -ItemName $itemName -Endpoint $path
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}