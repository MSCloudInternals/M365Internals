function Get-M365AdminVivaSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Viva settings data.

    .DESCRIPTION
        Reads Viva-related payloads from the admin center Viva endpoints captured in the settings
        HAR.

    .PARAMETER Name
        The Viva payload to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the selected payload, streaming individual array rows. Grouped
        views retain arrays in their properties.

    .PARAMETER RawJson
        Returns formatted JSON, preserving empty and single-item arrays. Takes
        precedence over Raw.

    .EXAMPLE
        Get-M365AdminVivaSetting -Name Modules

        Retrieves the Viva modules payload.

    .OUTPUTS
        Object
        Returns the selected Viva payload.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('AccountSkus', 'All', 'GlintClient', 'Modules', 'Roles')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $sectionParams = @{
            CacheKeyPrefix         = 'M365AdminVivaSetting'
            UnavailableDescription = 'The Viva endpoint returned no data for this setting in the current tenant.'
            Force                  = $Force
        }

        $path = switch ($Name) {
            { $_ -in 'AccountSkus', 'All' } { '/admin/api/tenant/accountSkus' }
            'GlintClient' { '/admin/api/viva/glint/lookupClient' }
            'Modules' { '/admin/api/viva/modules' }
            'Roles' { '/admin/api/viva/roles' }
        }

        if ($Name -eq 'All') {
            $result = [pscustomobject]@{
                Modules     = Get-M365AdminSettingSection -Name 'Modules' -Path '/admin/api/viva/modules' -Headers (Get-M365PortalContextHeaders -Context Viva) @sectionParams
                Roles       = Get-M365AdminSettingSection -Name 'Roles' -Path '/admin/api/viva/roles' -Headers (Get-M365PortalContextHeaders -Context Viva) @sectionParams
                GlintClient = Get-M365AdminSettingSection -Name 'GlintClient' -Path '/admin/api/viva/glint/lookupClient' -Headers (Get-M365PortalContextHeaders -Context Viva) @sectionParams
                AccountSkus = Get-M365AdminTenantAccountSkus -Path $path -Force:$Force -Raw:($Raw -or $RawJson)
            }

                $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.VivaSetting'
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        $headers = if ($Name -eq 'AccountSkus') { $null } else { Get-M365PortalContextHeaders -Context Viva }
        $result = Get-M365AdminSettingSection -Name $Name -Path $path -Headers $headers @sectionParams
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}