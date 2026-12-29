function Get-M365AdminNotification {
    <#
    .SYNOPSIS
        Retrieves the current user's Microsoft 365 admin notifications.

    .DESCRIPTION
        Retrieves a fresh snapshot from /admin/api/notifications using the active admin
        portal session. The response includes Notifications, ContinuePolling,
        PollingFreqInSecs, MaxPollCount, and any additional fields returned by the portal.
        Polling metadata is returned as data. The cmdlet makes a single bodyless GET.

    .PARAMETER Raw
        Returns the untyped notification envelope with its polling metadata.

    .PARAMETER RawJson
        Returns the complete envelope as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminNotification

        Retrieves the signed-in user's notification snapshot and polling metadata.

    .OUTPUTS
        M365Admin.Notification
        The default notification envelope with date text preserved.

        System.Management.Automation.PSCustomObject
        Raw returns the provider envelope.

        System.String
        RawJson returns the snapshot as JSON.
    #>
    [CmdletBinding()]
    [OutputType('M365Admin.Notification', [pscustomobject], [string])]
    param (
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $response = Invoke-M365PortalRequest -Path '/admin/api/notifications' -Method Get -SingleAttempt -SkipConnectionRefresh -RawResponse
        $payload = ConvertFrom-Json -InputObject $response.Content -DateKind String -NoEnumerate -ErrorAction Stop
        $result = $payload
        if (-not ($Raw -or $RawJson) -and $null -ne $payload -and $payload.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
            $result = Add-M365TypeName -InputObject $payload.PSObject.Copy() -TypeName 'M365Admin.Notification'
        }
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
}
