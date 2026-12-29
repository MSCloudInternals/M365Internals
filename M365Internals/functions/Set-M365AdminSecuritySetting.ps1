function Set-M365AdminSecuritySetting {
    <#
    .SYNOPSIS
        Updates Microsoft 365 admin center security settings.

    .DESCRIPTION
        Retrieves the current security settings payload, merges the provided setting values into
        that payload, and submits the updated result back to the Microsoft 365 admin center.

    .PARAMETER Name
        The security settings payload to update.

    .PARAMETER Settings
        The setting values to merge into the current payload before submitting the update.

    .PARAMETER Force
        Retained for compatibility. The baseline read always bypasses the cache.

    .PARAMETER PassThru
        Retrieves and returns the updated payload after the write succeeds.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $false } -WhatIf

        Previews changes to the Bing data collection security settings payload.

    .OUTPUTS
        Object
        Returns the admin-center write response, or the refreshed payload when `-PassThru` is used.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Force is retained for callers that still pass it. Baseline reads always bypass the cache.')]
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('BaselineSecurityMode', 'BingDataCollection', 'CustomerLockbox', 'DataAccess', 'GuestUserPolicy', 'NamePronunciation', 'O365GuestUser', 'PasswordExpirationPolicy', 'PasswordPolicy', 'PrivacyPolicy', 'PrivacyProfile', 'PrivilegedAccess', 'Pronouns', 'SecurityDefaults', 'Sharing', 'TenantLockbox')]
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
        $definition = Get-M365AdminSettingDefinition -Name $Name -TenantId $writeContext.TenantId
        $body = Get-M365AdminSettingsWritePayload -Path $definition.Path -ExpectedConnection $writeContext -Settings $Settings

        if ($PSCmdlet.ShouldProcess("Security setting '$Name'", "$($definition.Method) $($definition.Path)")) {
            Invoke-M365AdminSettingsWrite -Path $definition.Path -Method $definition.Method -Body $body -ExpectedConnection $writeContext -PassThru:$PassThru -Readback {
                Get-M365AdminSecuritySetting -Name $Name -Force
            }
        }
    }
}