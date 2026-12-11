function Get-M365AdminNotification {
    <#
    .SYNOPSIS
        Retrieves the current user's Microsoft 365 admin notifications.

    .DESCRIPTION
        Retrieves a fresh snapshot from /admin/api/notifications using the active admin
        portal session. The response includes Notifications, ContinuePolling,
        PollingFreqInSecs, MaxPollCount, and any additional fields returned by the portal.
        Polling metadata is returned as data. The cmdlet makes a single bodyless GET.

    .EXAMPLE
        Get-M365AdminNotification

        Retrieves the signed-in user's notification snapshot and polling metadata.

    .OUTPUTS
        System.Management.Automation.PSCustomObject
        The admin portal response envelope.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param ()

    process {
        $response = Invoke-M365PortalRequest -Path '/admin/api/notifications' -Method Get -SingleAttempt -SkipConnectionRefresh -RawResponse
        return ConvertFrom-Json -InputObject $response.Content -DateKind String -ErrorAction Stop
    }
}
