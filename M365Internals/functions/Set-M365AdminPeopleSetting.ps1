function Set-M365AdminPeopleSetting {
    <#
    .SYNOPSIS
        Updates Microsoft 365 admin center People settings.

    .DESCRIPTION
        Retrieves the current People settings payload, merges the provided setting values into
        that payload, preserves the untouched properties, and submits the updated result back
        to the Microsoft 365 admin center.

    .PARAMETER Name
        The People settings payload to update.

    .PARAMETER Settings
        The setting values to merge into the current payload before submitting the update.
        Only the supplied keys are overwritten; the remaining payload is preserved.

    .PARAMETER Force
        Retained for compatibility. The baseline read always bypasses the cache.

    .PARAMETER PassThru
        Retrieves and returns the updated payload after the write succeeds.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ isEnabledInOrganization = $true } -WhatIf

        Previews changes to the People Pronouns settings payload.

    .EXAMPLE
        Set-M365AdminPeopleSetting -Name NamePronunciation -Settings @{ isEnabledInOrganization = $true } -WhatIf

        Previews changes to the name pronunciation setting. To apply after confirmation and return the refreshed result, replace -WhatIf with -Confirm -PassThru.

    .OUTPUTS
        Object
        Returns the admin-center write response, or the refreshed payload when `-PassThru` is used.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Force is retained for callers that still pass it. Baseline reads always bypass the cache.')]
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('NamePronunciation', 'Pronouns')]
        [string]$Name,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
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
        $mergedKeys = @($Settings.Keys | Sort-Object) -join ', '

        if ($PSCmdlet.ShouldProcess("People setting '$Name'", "$($definition.Method.ToUpperInvariant()) $($definition.Path) (merge keys: $mergedKeys)")) {
            Invoke-M365AdminSettingsWrite -Path $definition.Path -Method $definition.Method -Body $body -ExpectedConnection $writeContext -PassThru:$PassThru -Readback {
                Get-M365AdminPeopleSetting -Name $Name -Force
            }
        }
    }
}
