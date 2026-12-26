function ConvertTo-M365AdminEnhancedRestoreStatus {
    <#
    .SYNOPSIS
        Projects an Enhanced Restore Graph batch into offboarding counts.

    .DESCRIPTION
        Parses integer counts from successful responses and preserves unfamiliar bodies.
        Missing or null response collections produce an empty RawResponses array.

    .PARAMETER InputObject
        The raw Graph batch returned for Enhanced Restore.

    .EXAMPLE
        ConvertTo-M365AdminEnhancedRestoreStatus -InputObject $batch

        Summarizes an existing batch without fetching it again.

    .OUTPUTS
        M365Admin.EnhancedRestoreStatus
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [AllowNull()]
        $InputObject
    )

    $summary = [pscustomobject]@{
        SiteOffboardingCount    = $null
        DriveOffboardingCount   = $null
        MailboxOffboardingCount = $null
        RawResponses            = @($InputObject.responses | Where-Object { $null -ne $_ })
    }

    foreach ($response in $summary.RawResponses) {
        $property = switch ($response.id) {
            'GetOffboardingSiteProtectionUnits'    { 'SiteOffboardingCount' }
            'GetOffboardingDriveProtectionUnits'   { 'DriveOffboardingCount' }
            'GetOffboardingMailboxProtectionUnits' { 'MailboxOffboardingCount' }
        }
        if (-not $property) { continue }
        if ($response.status -ne 200) {
            $summary.$property = $null
            continue
        }

        # Normalize integer text without coercing null, booleans or future response shapes.
        $body = $response.body
        $count = 0
        if (($body -is [string] -or $body -is [long]) -and [int]::TryParse($body, [ref]$count)) {
            $body = $count
        }
        $summary.$property = $body
    }

    return Add-M365TypeName -InputObject $summary -TypeName 'M365Admin.EnhancedRestoreStatus'
}
