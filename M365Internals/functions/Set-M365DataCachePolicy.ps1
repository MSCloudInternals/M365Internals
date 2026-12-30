function Set-M365DataCachePolicy {
    <#
    .SYNOPSIS
        Sets the in-memory data cache lifetime for this module instance.

    .DESCRIPTION
        Changes the lifetime of cached data across all tenants without connecting to a portal.
        Changing the effective value clears existing data entries. Broker entries and authentication
        lifetimes are unaffected. The preference survives reconnects until reset or module unload.

    .PARAMETER Minutes
        An integer from 0 through 1440. Zero disables data caching. The default is 15 minutes.
        Strings, fractional values and booleans are not accepted.

    .PARAMETER Reset
        Restores the default lifetime of 15 minutes.

    .PARAMETER WhatIf
        Previews the policy change without changing the cache.

    .PARAMETER Confirm
        Prompts before changing the policy and clearing cached data.

    .EXAMPLE
        Set-M365DataCachePolicy -Minutes 30 -WhatIf

        Previews a 30-minute data lifetime. Omit WhatIf to apply the change.

    .EXAMPLE
        Set-M365DataCachePolicy -Reset -WhatIf

        Previews restoring the default lifetime.

    .OUTPUTS
        None
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Duration')]
        [ValidateNotNull()]
        [object]$Minutes,

        [Parameter(Mandatory, ParameterSetName = 'Reset')]
        [switch]$Reset
    )

    if ($PSCmdlet.ParameterSetName -eq 'Reset') {
        if (-not $Reset) { throw 'Specify -Reset or provide -Minutes.' }
        $duration = $script:m365DefaultDataCacheMinutes
    }
    else {
        # Binding as int would silently round fractions and turn a null into zero.
        if ($Minutes.GetType() -notin [byte],[sbyte],[int16],[uint16],[int],[uint32],[long],[uint64] -or
            $Minutes -lt 0 -or $Minutes -gt 1440) {
            throw 'Minutes must be an integer between 0 and 1440.'
        }
        $duration = [int]$Minutes
    }

    if ($duration -eq $script:m365DataCacheMinutes) { return }
    if ($PSCmdlet.ShouldProcess('This module instance', "Set data cache lifetime to $duration minutes and clear cached data for all tenants")) {
        $script:m365DataCacheMinutes = $duration
        Clear-M365Cache -DataOnly
    }
}
