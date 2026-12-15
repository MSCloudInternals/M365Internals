function Get-M365AdminSettingsWriteBaseline {
    <#
    .SYNOPSIS
        Reads the original response shape for a full-document settings write.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter()]
        [hashtable]$Headers
    )

    Update-M365PortalConnectionSettings

    # Preserve the response shape so even a one-element array is rejected by the setter.
    # Keep the baseline out of the public cache while the write is being prepared.
    $result = Invoke-M365PortalRequest -Uri "https://admin.cloud.microsoft$Path" -Method Get -Headers $Headers -PreserveJsonArray -ErrorAction Stop
    $PSCmdlet.WriteObject($result, $false)
}
