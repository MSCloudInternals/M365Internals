function Set-M365AdminCopilotPinPolicy {
    <#
    .SYNOPSIS
        Updates the Copilot pin policy.

    .DESCRIPTION
        Retrieves the current Copilot pin policy payload, merges the provided values into that
        payload, and posts the updated result back to the Microsoft 365 admin center.

    .PARAMETER Settings
        The Copilot pin policy values to merge into the current payload before posting the update.

    .PARAMETER Force
        Retained for compatibility. The baseline read always bypasses the cache.

    .PARAMETER PassThru
        Retrieves and returns the updated policy after the write succeeds.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -Confirm:$false

        Updates the Copilot pin policy.

    .OUTPUTS
        Object
        Returns the admin-center write response, or the refreshed policy when `-PassThru` is used.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Force is retained for callers that still pass it. Baseline reads always bypass the cache.')]
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory)]
        [hashtable]$Settings,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$PassThru
    )

    process {
        $path = '/admin/api/settings/company/copilotpolicy/pin'
        $writeContext = Get-M365AdminSettingsWriteContext
        $currentSettings = Get-M365AdminSettingsWriteBaseline -Path $path
        Assert-M365PortalConnectionGeneration @writeContext
        $body = Merge-M365AdminSettingsPayload -CurrentSettings $currentSettings -Settings $Settings

        if ($PSCmdlet.ShouldProcess('Copilot pin policy', "POST $path")) {
            Assert-M365PortalConnectionGeneration @writeContext
            $result = Invoke-M365AdminRestMethod -Path $path -Method Post -Body $body -ExpectedConnection $writeContext -ErrorAction Stop
            Clear-M365Cache -TenantId $writeContext.TenantId

            if ($PassThru) {
                return Invoke-M365AdminSettingsReadback -ExpectedConnection $writeContext -RequestPath $path -WriteResult $result -Readback {
                    Get-M365AdminCopilotPinPolicy -Force
                }
            }

            if ($null -ne $result) {
                $PSCmdlet.WriteObject($result, $false)
            }
        }
    }
}