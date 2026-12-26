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
        Returns the raw People settings payload for the selected section.

    .PARAMETER RawJson
        Returns the raw People settings payload serialized as formatted JSON.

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

        switch ($Name) {
            'PersonInfoOnProfileCards' {
                $profileCardProperties = Get-M365AdminSettingSection -Name 'ProfileCardProperties' -Path ("/fd/peopleadminservice/{0}/profilecard/properties" -f $tenantId) @sectionParams
                $connectorProperties = Get-M365AdminSettingSection -Name 'ConnectorProperties' -Path ("/fd/peopleadminservice/{0}/connectorProperties" -f $tenantId) @sectionParams

                $result = [pscustomobject]@{
                    ProfileCardProperties = $profileCardProperties
                    ConnectorProperties   = $connectorProperties
                }

                $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.PeopleSetting.PersonInfoOnProfileCards'
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ProfileCardProperties' {
                $path = "/fd/peopleadminservice/{0}/profilecard/properties" -f $tenantId
            }
            'ConnectorProperties' {
                $path = "/fd/peopleadminservice/{0}/connectorProperties" -f $tenantId
            }
            'NamePronunciation' {
                $path = "/fd/peopleadminservice/{0}/settings/namePronunciation" -f $tenantId
            }
            'Pronouns' {
                $path = "/fd/peopleadminservice/{0}/settings/pronouns" -f $tenantId
            }
        }

        $result = Get-M365AdminSettingSection -Name $Name -Path $path @sectionParams
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}