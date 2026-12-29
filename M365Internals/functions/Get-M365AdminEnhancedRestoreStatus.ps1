function Get-M365AdminEnhancedRestoreStatus {
    <#
    .SYNOPSIS
        Retrieves enhanced restore offboarding status from the Microsoft 365 admin center.

    .DESCRIPTION
        Summarizes site, drive and mailbox offboarding counts from a Graph batch.
        Missing responses, non-200 responses and null bodies yield null counts.
        For HTTP 200, the cmdlet converts integer text and Int64 values to Int32
        when in range and preserves all other bodies as received.

        RawResponses contains the original non-null subresponses, or an empty array
        if none are present.

    .PARAMETER Force
        Clears both the summary and raw batch caches before fetching a new batch.

    .PARAMETER Raw
        Returns the complete Graph batch response.

    .PARAMETER RawJson
        Returns the complete batch as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminEnhancedRestoreStatus

        Retrieves the current enhanced restore offboarding counts.

    .OUTPUTS
        M365Admin.EnhancedRestoreStatus
        The default summary contains SiteOffboardingCount, DriveOffboardingCount,
        MailboxOffboardingCount and RawResponses. -Raw returns the batch object
        and -RawJson returns a System.String containing formatted JSON.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    begin {
        Update-M365PortalConnectionSettings
    }

    process {
        $summaryCacheKey = 'M365AdminEnhancedRestoreStatus'
        $rawCacheKey = 'M365AdminEnhancedRestoreStatus:Raw'
        if ($Force) {
            Write-Verbose 'Force parameter specified, bypassing cache'
            Clear-M365Cache -CacheKey $summaryCacheKey
            Clear-M365Cache -CacheKey $rawCacheKey
        }
        else {
            $cacheKey = if ($Raw -or $RawJson) { $rawCacheKey } else { $summaryCacheKey }
            $currentCacheValue = Get-M365Cache -CacheKey $cacheKey -ErrorAction SilentlyContinue
            if ($currentCacheValue -and $currentCacheValue.NotValidAfter -gt (Get-Date)) {
                Write-Verbose "Using cached $cacheKey data"
                return Resolve-M365AdminOutput -DefaultValue $currentCacheValue.Value -Raw:$Raw -RawJson:$RawJson
            }
        }

        $batchBody = @{
            requests = @(
                @{
                    id     = 'GetOffboardingSiteProtectionUnits'
                    method = 'GET'
                    url    = 'solutions/backupRestore/protectionUnits/microsoft.graph.siteProtectionUnit/$count?$filter=offboardRequestedDateTime gt 0001-01-01'
                },
                @{
                    id     = 'GetOffboardingDriveProtectionUnits'
                    method = 'GET'
                    url    = 'solutions/backupRestore/protectionUnits/microsoft.graph.driveProtectionUnit/$count?$filter=offboardRequestedDateTime gt 0001-01-01'
                },
                @{
                    id     = 'GetOffboardingMailboxProtectionUnits'
                    method = 'GET'
                    url    = 'solutions/backupRestore/protectionUnits/microsoft.graph.mailboxProtectionUnit/$count?$filter=offboardRequestedDateTime gt 0001-01-01'
                }
            )
        }

        $readContext = Get-M365CacheReadContext
        try {
            $result = Invoke-M365AdminGraphRequest -Path '/beta/$batch' -Method Post -AdminAppRequest '/Settings/enhancedRestore' -Body $batchBody
        }
        catch {
            Assert-M365CacheReadConnection -Context $readContext
            throw "Failed to retrieve M365 admin enhanced restore status: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        $summary = ConvertTo-M365AdminEnhancedRestoreStatus -InputObject $result

        Assert-M365CacheReadConnection -Context $readContext
        if ((@($result.responses | Where-Object { $_.status -ge 400 })).Count -eq 0) {
            Set-M365Cache -CacheKey $summaryCacheKey -Value $summary -TTLMinutes 15 | Out-Null
            Assert-M365CacheReadConnection -Context $readContext
            Set-M365Cache -CacheKey $rawCacheKey -Value $result -TTLMinutes 15 | Out-Null
        }

        return Resolve-M365AdminOutput -DefaultValue $summary -RawValue $result -Raw:$Raw -RawJson:$RawJson
    }
}