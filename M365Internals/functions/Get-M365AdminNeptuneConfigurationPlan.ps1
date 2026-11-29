function Get-M365AdminNeptuneConfigurationPlan {
    <#
    .SYNOPSIS
        Retrieves Neptune licensing configuration plans.

    .DESCRIPTION
        Reads the configuration-plan collection from the Microsoft 365 admin center Billing and licenses API.
        The Copilot Code and Cost management pages both read this collection.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the portal response envelope.

    .PARAMETER RawJson
        Returns the portal response envelope as formatted JSON.

    .EXAMPLE
        Get-M365AdminNeptuneConfigurationPlan

        Retrieves the configuration-plan collection in the response's value property.

    .OUTPUTS
        Object
        Returns the response envelope with a value array.
    #>
    [CmdletBinding()]
    param (
        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $result = Get-M365AdminPortalData -Path '/admin/api/neptunelicensing/configurationplans' -CacheKey 'M365AdminNeptuneConfigurationPlan' -Method Get -Force:$Force
        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.NeptuneConfigurationPlan'
    }
}
