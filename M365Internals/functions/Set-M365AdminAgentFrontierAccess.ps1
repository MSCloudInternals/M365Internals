function Set-M365AdminAgentFrontierAccess {
    <#
    .SYNOPSIS
        Updates the Agents Frontier access policy.

    .DESCRIPTION
        Retrieves the current Frontier access payload, merges the provided values into that
        payload, and posts the updated result back to the Microsoft 365 admin center.

    .PARAMETER Settings
        The Frontier access values to merge into the current payload before posting the update.

    .PARAMETER Force
        Retained for compatibility. The baseline read always bypasses the cache.

    .PARAMETER PassThru
        Retrieves and returns the updated policy after the write succeeds.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = 0 } -Confirm:$false

        Updates the Agents Frontier access policy.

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
        $writeContext = Get-M365AdminSettingsWriteContext
        $path = '/admin/api/settings/company/frontier/access'
        $currentSettings = Get-M365AdminSettingsWriteBaseline -Path $path
        Assert-M365PortalConnectionGeneration @writeContext
        $body = Merge-M365AdminSettingsPayload -CurrentSettings $currentSettings -Settings $Settings

        if ($PSCmdlet.ShouldProcess('Agent Frontier access policy', "POST $path")) {
            Assert-M365PortalConnectionGeneration @writeContext
            $result = Invoke-M365AdminRestMethod -Path $path -Method Post -Body $body -ExpectedConnection $writeContext -ErrorAction Stop
            Clear-M365Cache -TenantId $writeContext.TenantId

            if ($PassThru) {
                return Invoke-M365AdminSettingsReadback -ExpectedConnection $writeContext -RequestPath $path -WriteResult $result -Readback {
                    Get-M365AdminAgentFrontierAccess -Force
                }
            }

            if ($null -ne $result) {
                $PSCmdlet.WriteObject($result, $false)
            }
        }
    }
}