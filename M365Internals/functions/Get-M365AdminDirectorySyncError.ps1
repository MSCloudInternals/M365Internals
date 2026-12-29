function Get-M365AdminDirectorySyncError {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center directory sync errors.

    .DESCRIPTION
        Reads one provider response from Settings > Directory sync errors. By default
        the complete response is preserved. Filter, Skip or First selects a local
        page from ObjectsWithErrorsList or a bare array. Filtering precedes paging.
        Local paging never follows ListContext or limits the upstream response.
        Use the default view to inspect the provider's page boundaries.

    .PARAMETER Filter
        Match all specified top-level string fields by literal, case-insensitive
        equality. Missing fields do not match. Use keys from the returned rows.

    .PARAMETER Skip
        Number of matching rows to skip locally. Defaults to zero.

    .PARAMETER First
        Maximum matching rows to return locally, from 1 to 1000. Defaults to
        100 when any local selection option is specified.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the original payload or streams the selected rows.

    .PARAMETER RawJson
        Returns the raw directory sync errors payload as JSON. Local selections always serialize as an array.

    .EXAMPLE
        Get-M365AdminDirectorySyncError

        Retrieves the current directory sync errors list.

    .EXAMPLE
        Get-M365AdminDirectorySyncError -Skip 25 -First 25

        Returns the second local page of 25 rows from the cached provider response.

    .OUTPUTS
        Object
        Returns a typed result with RawData and, for local selections, Items.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson,

        [Parameter()]
        [ValidateNotNull()]
        [hashtable]$Filter,

        [Parameter()]
        [ValidateRange(0, 2147483647)]
        [int]$Skip = 0,

        [Parameter()]
        [ValidateRange(1, 1000)]
        [int]$First = 100
    )

    begin {
        $selectRows = $PSBoundParameters.ContainsKey('Filter') -or
            $PSBoundParameters.ContainsKey('Skip') -or $PSBoundParameters.ContainsKey('First')
        if ($PSBoundParameters.ContainsKey('Filter')) {
            if ($Filter.psbase.Count -eq 0) { throw 'Filter must contain at least one field.' }
            foreach ($pair in $Filter.GetEnumerator()) {
                if ($pair.Key -isnot [string] -or [string]::IsNullOrWhiteSpace($pair.Key) -or $pair.Value -isnot [string]) {
                    throw 'Filter requires nonblank field names and string values.'
                }
            }
        }
        Update-M365PortalConnectionSettings
    }

    process {
        $cacheKey = 'M365AdminDirectorySyncError:List'
        $entry = if (-not $Force) { Get-M365Cache -CacheKey $cacheKey -ErrorAction SilentlyContinue }
        if ($entry -and $entry.NotValidAfter -gt (Get-Date)) {
            Write-Verbose "Using cached $cacheKey data"
            $rawResult = $entry.Value
        }
        else {
            if ($Force) { Clear-M365Cache -CacheKey $cacheKey }
            $readContext = Get-M365CacheReadContext
            try {
                $rawResult = Invoke-M365AdminRestMethod -Path '/admin/api/dirsyncerrors/listdirsyncerrors' -Method Post -Body @{}
            }
            finally {
                Assert-M365CacheReadConnection -Context $readContext
            }
            Set-M365Cache -CacheKey $cacheKey -Value $rawResult -TTLMinutes 15 | Out-Null
        }

        if ($selectRows) {
            $rows = $rawResult
            if ($null -ne $rawResult -and $rawResult -isnot [array]) {
                $list = $rawResult.PSObject.Properties['ObjectsWithErrorsList']
                if ($null -ne $list) { $rows = $list.Value }
            }
            if ($rows -isnot [array]) { throw 'Directory sync response has no usable error list.' }

            $remaining = $Skip
            $page = [System.Collections.Generic.List[object]]::new()
            :row foreach ($item in $rows) {
                if ($null -eq $item) { continue }
                if ($null -ne $Filter) {
                    foreach ($pair in $Filter.GetEnumerator()) {
                        $field = $item.PSObject.Properties[$pair.Key]
                        if ($null -eq $field -or $field.Value -isnot [string] -or
                            -not [string]::Equals($field.Value, $pair.Value, [StringComparison]::OrdinalIgnoreCase)) {
                            continue row
                        }
                    }
                }
                if ($remaining -gt 0) { $remaining--; continue }
                $page.Add($item)
                if ($page.Count -eq $First) { break }
            }
            $rawResult = $page.ToArray()
        }
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName 'M365Admin.DirectorySyncError' -Category 'Directory synchronization' -ItemName 'DirectorySyncErrors' -Endpoint '/admin/api/dirsyncerrors/listdirsyncerrors'
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}