function Get-M365AdminGroup {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center group data.

    .DESCRIPTION
        Reads group-related payloads exposed by the admin center groups endpoints.

    .PARAMETER Name
        The group payload to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER PageToken
        The opaque continuation value returned by the previous Groups page. Omit
        PageToken to retrieve the first page. Each call returns one page.

    .PARAMETER Raw
        Returns the raw group payload for the selected view.

    .PARAMETER RawJson
        Returns the raw group payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminGroup -Name Labels

        Retrieves the group labels payload.

    .EXAMPLE
        $first = Get-M365AdminGroup -Name Groups -Raw
        if ($first.PageToken) {
            $second = Get-M365AdminGroup -Name Groups -PageToken $first.PageToken -Raw
            $isLastPage = $null -eq $second.PageToken
        }

        Pass the first page's PageToken directly to the second call. The service
        returns a null PageToken on the last page.

    .OUTPUTS
        Object
        Returns the selected group payload.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Position = 0)]
        [ValidateSet('Groups', 'Labels', 'Permissions')]
        [string]$Name = 'Groups',

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string]$PageToken,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    begin {
        if ($PSBoundParameters.ContainsKey('PageToken') -and $Name -ne 'Groups') {
            throw 'PageToken is supported only for the Groups view.'
        }
        Update-M365PortalConnectionSettings
    }

    process {
        if ($Name -eq 'Groups') {
            $cacheKey = 'M365AdminGroup:Groups'
            if ($PSBoundParameters.ContainsKey('PageToken')) {
                $tokenBytes = [Text.Encoding]::UTF8.GetBytes($PageToken)
                $tokenHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($tokenBytes))
                $cacheKey = '{0}:Page:{1}' -f $cacheKey, $tokenHash
            }
            if ($Force) {
                Write-Verbose 'Force parameter specified, bypassing cache'
                Clear-M365Cache -CacheKey $cacheKey
            }
            else {
                $currentCacheValue = Get-M365Cache -CacheKey $cacheKey -ErrorAction SilentlyContinue
                if ($currentCacheValue -and $currentCacheValue.NotValidAfter -gt (Get-Date)) {
                    Write-Verbose "Using cached $cacheKey data"
                    $result = ConvertTo-M365AdminResult -InputObject $currentCacheValue.Value -TypeName 'M365Admin.Group.Groups' -Category 'Groups' -ItemName 'Groups' -Endpoint '/admin/api/groups/GetGroups'
                    return Resolve-M365AdminOutput -DefaultValue $result -RawValue $currentCacheValue.Value -JsonDepth 100 -Raw:$Raw -RawJson:$RawJson
                }
            }

            $readContext = Get-M365CacheReadContext
            $result = Invoke-M365PortalRequest -CacheReadContext $readContext -Path '/admin/api/groups/GetGroups' -Method Post -Headers @{ 'x-adminapp-request' = '/orgsettings/payasyougo' } -Body @{
                PageToken = if ($PSBoundParameters.ContainsKey('PageToken')) { $PageToken } else { $null }
                GroupTypes = $null
                SearchString = ''
                SortDirection = 0
                SortField = 'GroupName'
            } -RawResponse

            $parsedResult = $null
            if (-not [string]::IsNullOrWhiteSpace($result.Content)) {
                try {
                    $parsedResult = ConvertFrom-Json -InputObject $result.Content -NoEnumerate -ErrorAction Stop
                    $pageTokenProperty = if ($null -ne $parsedResult) { $parsedResult.PSObject.Properties['PageToken'] }
                    if ($pageTokenProperty -and $pageTokenProperty.Value -is [datetime]) {
                        # Recover the opaque cursor text while retaining normal date conversion elsewhere.
                        $parsedResult.PageToken = (ConvertFrom-Json -InputObject $result.Content -DateKind String -ErrorAction Stop).PageToken
                    }
                }
                catch {
                    throw 'Could not decode the Groups JSON response.'
                }
            }

            Assert-M365CacheReadConnection -Context $readContext
            if ($null -ne $parsedResult) {
                Set-M365Cache -CacheKey $cacheKey -Value $parsedResult -TTLMinutes 15 | Out-Null
            }
            $result = ConvertTo-M365AdminResult -InputObject $parsedResult -TypeName 'M365Admin.Group.Groups' -Category 'Groups' -ItemName 'Groups' -Endpoint '/admin/api/groups/GetGroups'
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue $parsedResult -JsonDepth 100 -Raw:$Raw -RawJson:$RawJson
        }

        $path = switch ($Name) {
            'Labels' { '/admin/api/groups/labels' }
            'Permissions' { '/admin/api/groups/permissions' }
        }

        $rawResult = Get-M365AdminPortalData -Path $path -CacheKey "M365AdminGroup:$Name" -Force:$Force
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.Group.{0}" -f $Name) -Category 'Groups' -ItemName $Name -Endpoint $path
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}
