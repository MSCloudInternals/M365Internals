function Set-M365AdminAppSetting {
    <#
    .SYNOPSIS
        Updates Microsoft 365 admin center app settings.

    .DESCRIPTION
        Retrieves the current app settings payload, merges the provided setting values into that
        payload, and posts the updated result back to the Microsoft 365 admin center.

    .PARAMETER Name
        The app settings payload to update.

    .PARAMETER Settings
        The setting values to merge into the current payload before posting the update.

    .PARAMETER Force
        Retained for compatibility. The baseline read always bypasses the cache.

    .PARAMETER PassThru
        Retrieves and returns the updated payload after the write succeeds.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminAppSetting -Name OfficeScripts -Settings @{ EnabledOption = 1 } -Confirm:$false

        Updates the Office Scripts app settings payload.

    .OUTPUTS
        Object
        Returns the admin-center write response, or the refreshed payload when `-PassThru` is used.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Force is retained for callers that still pass it. Baseline reads always bypass the cache.')]
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Bookings', 'Calendar', 'CalendarSharing', 'Cortana', 'DirectorySynchronization', 'Dynamics365ConnectionGraph', 'Dynamics365CustomerVoice', 'Dynamics365SalesInsights', 'DynamicsCrm', 'EndUserCommunications', 'Learning', 'LoopPolicy', 'Mail', 'Microsoft365OnTheWeb', 'MicrosoftCommunicationToUsers', 'MicrosoftForms', 'MicrosoftGraphDataConnect', 'MicrosoftLoop', 'MicrosoftTeams', 'O365DataPlan', 'OfficeForms', 'OfficeFormsPro', 'OfficeOnline', 'OfficeScripts', 'Planner', 'Project', 'SharePoint', 'SitesSharing', 'SkypeTeams', 'Store', 'Sway', 'ToDo', 'UserOwnedAppsAndServices', 'UserSoftware', 'VivaLearning', 'Whiteboard')]
        [string]$Name,

        [Parameter(Mandatory)]
        [hashtable]$Settings,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$PassThru
    )

    process {
        $writeContext = Get-M365AdminSettingsWriteContext
        $path = Get-M365AdminAppSettingPath -Name $Name
        $headers = if ($Name -in @('Microsoft365OnTheWeb', 'OfficeOnline')) {
            Get-M365PortalContextHeaders -Context OfficeOnline
        }
        $currentSettings = Get-M365AdminSettingsWriteBaseline -Path $path -Headers $headers
        Assert-M365PortalConnectionGeneration @writeContext
        if ($Name -eq 'Store' -and $currentSettings -is [bool]) {
            $currentSettings = [pscustomobject]@{ Enabled = $currentSettings }
        }
        $body = Merge-M365AdminSettingsPayload -CurrentSettings $currentSettings -Settings $Settings

        if ($PSCmdlet.ShouldProcess("App setting '$Name'", "POST $path")) {
            Assert-M365PortalConnectionGeneration @writeContext
            $result = Invoke-M365AdminRestMethod -Path $path -Method Post -Body $body -ExpectedConnection $writeContext -ErrorAction Stop
            Clear-M365Cache -TenantId $writeContext.TenantId

            if ($PassThru) {
                return Invoke-M365AdminSettingsReadback -ExpectedConnection $writeContext -RequestPath $path -WriteResult $result -Readback {
                    Get-M365AdminAppSetting -Name $Name -Force
                }
            }

            if ($null -ne $result) {
                $PSCmdlet.WriteObject($result, $false)
            }
        }
    }
}
