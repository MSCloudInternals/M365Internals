function Set-M365AdminUserOwnedAppSetting {
    <#
    .SYNOPSIS
        Updates Microsoft 365 admin center user-owned apps and services settings.

    .DESCRIPTION
        Updates the user-owned apps and services experience by toggling Office Store access,
        in-app purchases and trials, and the auto-claim licensing policy. If a later write
        fails, the cmdlet clears the tenant cache without undoing earlier writes.
        Catch M365UserOwnedAppPartialUpdate and inspect $_.TargetObject.CompletedSettings
        for acknowledged parameter names and $_.TargetObject.StoppedAt for the step
        that stopped processing. Acknowledgement does not verify persisted state.
        Verify the original account and tenant and use
        Get-M365AdminUserOwnedAppSetting -Force before retrying an uncertain write.

    .PARAMETER LetUsersAccessOfficeStore
        Controls whether users can access the Office Store.

    .PARAMETER LetUsersStartTrials
        Controls whether users can start in-app purchases and trials.

    .PARAMETER LetUsersAutoClaimLicenses
        Controls whether users can auto-claim licenses.

    .PARAMETER PassThru
        Retrieves and returns the grouped user-owned apps payload after the writes succeed
        if the original connection can still be verified.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the updates.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the updates.

    .EXAMPLE
        Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $false -WhatIf

        Previews changes to the Office Store and trial settings for user-owned apps.

    .OUTPUTS
        Object
        Returns the grouped user-owned apps payload when `-PassThru` is used.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter()]
        [nullable[bool]]$LetUsersAccessOfficeStore,

        [Parameter()]
        [nullable[bool]]$LetUsersStartTrials,

        [Parameter()]
        [nullable[bool]]$LetUsersAutoClaimLicenses,

        [Parameter()]
        [switch]$PassThru
    )

    process {
        $completed = [System.Collections.Generic.List[string]]::new()

        if (($null -eq $LetUsersAccessOfficeStore) -and ($null -eq $LetUsersStartTrials) -and ($null -eq $LetUsersAutoClaimLicenses)) {
            throw 'At least one user-owned apps setting value must be provided.'
        }

        if (-not $WhatIfPreference) {
            $writeContext = Get-M365AdminSettingsWriteContext
        }

        try {
            if ($null -ne $LetUsersAccessOfficeStore) {
                $step = 'LetUsersAccessOfficeStore'
                $store = Get-M365AdminSettingDefinition -Name StoreAccess
                if ($PSCmdlet.ShouldProcess('User-owned apps Office Store access', "$($store.Method.ToUpperInvariant()) $($store.Path)")) {
                    Assert-M365PortalConnectionGeneration @writeContext
                    $null = Invoke-M365AdminRestMethod -Path $store.Path -Method $store.Method -Body @{
                        Enabled = $LetUsersAccessOfficeStore
                    } -ExpectedConnection $writeContext -ErrorAction Stop
                    $completed.Add($step)
                }
            }

            if ($null -ne $LetUsersStartTrials) {
                $step = 'LetUsersStartTrials'
                $trialState = $LetUsersStartTrials.ToString().ToLowerInvariant()
                $trial = Get-M365AdminSettingDefinition -Name LetUsersStartTrials
                $trial.Path = $trial.Path -f $trialState
                if ($PSCmdlet.ShouldProcess('User-owned apps in-app purchases and trials', "$($trial.Method.ToUpperInvariant()) $($trial.Path)")) {
                    Assert-M365PortalConnectionGeneration @writeContext
                    $null = Invoke-M365AdminRestMethod -Path $trial.Path -Method $trial.Method -ExpectedConnection $writeContext -ErrorAction Stop
                    $completed.Add($step)
                }
            }

            if ($null -ne $LetUsersAutoClaimLicenses) {
                $step = 'LetUsersAutoClaimLicenses'
                $autoClaim = Get-M365AdminSettingDefinition -Name AutoClaimPolicy
                if ($PSCmdlet.ShouldProcess('User-owned apps auto-claim licensing policy', "$($autoClaim.Method.ToUpperInvariant()) $($autoClaim.Path)")) {
                    Assert-M365PortalConnectionGeneration @writeContext
                    $null = Invoke-M365AdminRestMethod -Path $autoClaim.Path -Method $autoClaim.Method -Body @{
                        policyValue = if ($LetUsersAutoClaimLicenses) { 'Enabled' } else { 'Disabled' }
                    } -ExpectedConnection $writeContext -ErrorAction Stop
                    $completed.Add($step)
                }
            }
        }
        catch {
            if ($completed.Count) {
                $progress = [pscustomobject]@{
                    CompletedSettings = $completed.ToArray()
                    StoppedAt         = $step
                }
                $message = "A user-owned apps update failed after an earlier update succeeded: $($_.Exception.Message) Acknowledged: $($completed -join ', '). Stopped at: $step."
                throw [System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message),
                    'M365UserOwnedAppPartialUpdate',
                    [System.Management.Automation.ErrorCategory]::WriteError,
                    $progress
                )
            }
            throw
        }
        finally {
            if ($completed.Count) {
                Clear-M365Cache -TenantId $writeContext.TenantId
            }
        }

        if (-not $completed.Count) {
            return
        }

        if ($PassThru) {
            $readPaths = foreach ($setting in 'StoreAccess', 'InAppPurchasesAllowed', 'AutoClaimPolicy') {
                (Get-M365AdminSettingDefinition -Name $setting).Path
            }
            Invoke-M365AdminSettingsReadback -ExpectedConnection $writeContext -RequestPath $readPaths -Readback {
                Get-M365AdminUserOwnedAppSetting -Force
            }
        }
    }
}
