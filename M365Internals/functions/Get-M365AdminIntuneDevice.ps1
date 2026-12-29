function Get-M365AdminIntuneDevice {
    <#
    .SYNOPSIS
        Retrieve the Intune device list from the Microsoft 365 admin center

    .DESCRIPTION
        Reads the device projection returned by the admin center using the current portal
        session. By default, emits each device's display name, operating system, and
        compliance state. The provider response is cached in memory for up to 15 minutes.

        The endpoint was observed in an authenticated portal session. A standalone
        read passed in a test tenant. Minimum permissions remain unknown.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns each device as a case-sensitive dictionary with all provider fields,
        including any associated user data.

    .PARAMETER RawJson
        Returns the full provider payload as a JSON array, including any associated user data.

    .EXAMPLE
        Get-M365AdminIntuneDevice

        Retrieves the default device summary fields.

    .EXAMPLE
        Get-M365AdminIntuneDevice -RawJson

        Retrieves the complete device list as a JSON array.

    .OUTPUTS
        Object
        M365Admin.IntuneDevice
        Returns device summaries by default, provider records with Raw, or a JSON string with RawJson.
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

    process {
        Update-M365PortalConnectionSettings
        $cacheKey = 'M365AdminIntuneDevice:List'
        $cached = if (-not $Force) { Get-M365Cache -CacheKey $cacheKey }
        $content = if ($cached) {
            Write-Verbose 'Using cached Microsoft 365 admin center Intune device data.'
            $cached.Value
        }
        else {
            $readContext = Get-M365CacheReadContext
            $response = Invoke-M365PortalRequest -CacheReadContext $readContext -Path '/admin/api/Intune/devices' -Method Get -RawResponse
            $response.Content
        }

        try {
            $devices = ConvertFrom-Json -InputObject $content -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop
        }
        catch {
            throw 'The Intune devices endpoint returned invalid JSON.'
        }

        if ($devices -isnot [array]) {
            throw 'The Intune devices endpoint did not return the expected JSON array.'
        }

        if (-not $cached) {
            Assert-M365CacheReadConnection -Context $readContext
            # Store the response text so callers cannot mutate cached records through -Raw.
            Set-M365Cache -CacheKey $cacheKey -Value $content | Out-Null
        }

        if ($Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $devices -Raw:$Raw -RawJson:$RawJson
        }

        foreach ($device in $devices) {
            $summary = [pscustomobject]@{
                DisplayName     = $device['DisplayName']
                OperatingSystem = $device['OperatingSystem']
                ComplianceState = $device['ComplianceState']
            }
            Add-M365TypeName -InputObject $summary -TypeName 'M365Admin.IntuneDevice'
        }
    }
}
