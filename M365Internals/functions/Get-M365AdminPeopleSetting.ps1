function Get-M365AdminPeopleSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center People settings data.

    .DESCRIPTION
        Reads the People settings payloads used by the Org settings people experience,
        including profile card property configuration, name pronunciation, and pronouns.

    .PARAMETER Name
        The People settings payload to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the selected payload, streaming individual array rows. Grouped
        views retain arrays in their properties.

    .PARAMETER RawJson
        Returns formatted JSON, preserving empty and single-item arrays. Takes
        precedence over Raw.

    .EXAMPLE
        Get-M365AdminPeopleSetting -Name PersonInfoOnProfileCards

        Retrieves the People settings profile card configuration payloads.

    .OUTPUTS
        Object
        Returns the selected People settings payload.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('ConnectorProperties', 'NamePronunciation', 'PersonInfoOnProfileCards', 'ProfileCardProperties', 'Pronouns')]
        [string]$Name = 'PersonInfoOnProfileCards',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $tenantId = Get-M365PortalTenantId
        $sectionParams = @{
            CacheKeyPrefix         = 'M365AdminPeopleSetting'
            UnavailableDescription = 'The People settings endpoint returned no data for this setting in the current tenant.'
            Force                  = $Force.IsPresent
        }

        if ($Name -eq 'PersonInfoOnProfileCards') {
            $profileCard = Get-M365AdminSettingDefinition -Name ProfileCardProperties -TenantId $tenantId
            $connector = Get-M365AdminSettingDefinition -Name ConnectorProperties -TenantId $tenantId
            $profileCardProperties = Get-M365AdminSettingSection -Name 'ProfileCardProperties' -Path $profileCard.Path @sectionParams
            $connectorProperties = Get-M365AdminSettingSection -Name 'ConnectorProperties' -Path $connector.Path @sectionParams

            $result = [pscustomobject]@{
                ProfileCardProperties = $profileCardProperties
                ConnectorProperties   = $connectorProperties
            }

            $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.PeopleSetting.PersonInfoOnProfileCards'
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        $definition = Get-M365AdminSettingDefinition -Name $Name -TenantId $tenantId
        $result = Get-M365AdminSettingSection -Name $Name -Path $definition.Path @sectionParams
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}