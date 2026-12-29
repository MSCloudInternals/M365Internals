function Get-M365AdminCompanySetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center company settings.

    .DESCRIPTION
        Reads company settings payloads exposed under the admin center company settings surface.

    .PARAMETER Name
        The company settings payload to retrieve. All is the default and excludes
        SharePointSiteCreationSources and SharePointInternalTenantSettings.
        Request either read-only SharePoint setting by name.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the selected payload, streaming individual array rows. Grouped
        views retain arrays in their properties.

    .PARAMETER RawJson
        Returns formatted JSON, preserving empty and single-item arrays. Takes
        precedence over Raw.

    .EXAMPLE
        Get-M365AdminCompanySetting -Name Profile

        Retrieves the company profile settings payload.

    .EXAMPLE
        Get-M365AdminCompanySetting -Name SharePointSiteCreationSources

        Retrieves the SharePoint site creation source catalog. Each entry in value
        contains the source Id, Name, and DisplayName.

    .EXAMPLE
        Get-M365AdminCompanySetting -Name SharePointInternalTenantSettings

        Requests only DefaultSharingLinkType, DefaultLinkPermission, MajorVersionLimit,
        and ExpireVersionsAfterDays for the SharePoint tenant.

    .OUTPUTS
        Object
        Returns the selected company settings payload.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('All', 'CustomThemes', 'CustomTilesForApps', 'DataLocation', 'HelpDesk', 'HelpDeskInformation', 'KeyboardShortcuts', 'OrganizationInformation', 'Profile', 'ReleasePreferences', 'ReleaseTrack', 'SendEmailNotificationsFromYourDomain', 'SendFromAddress', 'SharePointInternalTenantSettings', 'SharePointSiteCreationSources', 'SupportIntegration', 'Theme', 'Tile')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $forceRequested = $Force
        $allNames = @(
            'Theme',
            'Tile',
            'HelpDesk',
            'Profile',
            'ReleaseTrack',
            'SendFromAddress',
            'SupportIntegration',
            'DataLocation',
            'KeyboardShortcuts'
        )

        function Get-CompanySettingView {
            param (
                [Parameter(Mandatory)]
                [string]$Name
            )

            if ($Name -eq 'DataLocation') {
                $dataLocationHeaders = Get-M365PortalContextHeaders -Context DataLocation
                $rawResult = [ordered]@{
                    DataLocationAndCommitments = Get-M365AdminPortalData -Path '/admin/api/tenant/datalocationandcommitments' -CacheKey 'M365AdminCompanySetting:DataLocationAndCommitments' -Headers $dataLocationHeaders -Force:$forceRequested -PreserveJsonArray
                    LocalDataLocation = Get-M365AdminPortalData -Path '/admin/api/tenant/localdatalocation' -CacheKey 'M365AdminCompanySetting:LocalDataLocation' -Headers $dataLocationHeaders -Force:$forceRequested -PreserveJsonArray
                }

                $items = [ordered]@{
                    DataLocationAndCommitments = ConvertTo-M365AdminResult -InputObject $rawResult.DataLocationAndCommitments -TypeName 'M365Admin.CompanySetting.DataLocationAndCommitments' -Category 'Company settings' -ItemName 'DataLocationAndCommitments' -Endpoint '/admin/api/tenant/datalocationandcommitments'
                    LocalDataLocation = ConvertTo-M365AdminResult -InputObject $rawResult.LocalDataLocation -TypeName 'M365Admin.CompanySetting.LocalDataLocation' -Category 'Company settings' -ItemName 'LocalDataLocation' -Endpoint '/admin/api/tenant/localdatalocation'
                }

                $defaultResult = New-M365AdminResultBundle -TypeName 'M365Admin.CompanySetting.DataLocation' -Category 'Company settings' -Items $items -RawData ([pscustomobject]$rawResult)
                return [pscustomobject]@{
                    Name = $Name
                    Path = '/admin/api/tenant/datalocationandcommitments'
                    Raw = [pscustomobject]$rawResult
                    Default = $defaultResult
                }
            }

            if ($Name -eq 'KeyboardShortcuts') {
                $defaultResult = New-M365AdminUnavailableResult -Name 'Keyboard shortcuts' -Description 'The Org settings Keyboard shortcuts item appears to be a static help surface rather than a dedicated settings API.' -Reason 'Informational'
                Add-Member -InputObject $defaultResult -NotePropertyName Shortcut -NotePropertyValue 'Shift+?' -Force
                return [pscustomobject]@{
                    Name = $Name
                    Path = $null
                    Raw = $defaultResult
                    Default = $defaultResult
                }
            }

            $definition = Get-M365AdminSettingDefinition -Name $Name
            $canonicalName = if ($definition.Name -eq $Name) { $Name } else { $definition.Name }

            $sectionParams = @{
                CacheKeyPrefix         = 'M365AdminCompanySetting'
                UnavailableDescription = 'The portal did not return a settings payload for this company setting in the current tenant.'
                Force                  = $forceRequested
            }
            $rawResult = Get-M365AdminSettingSection -Name $canonicalName -Path $definition.Path @sectionParams
            $defaultResult = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.CompanySetting.{0}" -f $canonicalName) -Category 'Company settings' -ItemName $canonicalName -Endpoint $definition.Path

            return [pscustomobject]@{
                Name = $canonicalName
                Path = $definition.Path
                Raw = $rawResult
                Default = $defaultResult
            }
        }

        if ($Name -eq 'All') {
            $rawResults = [ordered]@{}
            $defaultResults = [ordered]@{}

            foreach ($itemName in $allNames) {
                $view = Get-CompanySettingView -Name $itemName
                $rawResults[$itemName] = $view.Raw
                $defaultResults[$itemName] = $view.Default
            }

            $result = New-M365AdminResultBundle -TypeName 'M365Admin.CompanySetting' -Category 'Company settings' -Items $defaultResults -RawData ([pscustomobject]$rawResults)
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue ([pscustomobject]$rawResults) -Raw:$Raw -RawJson:$RawJson
        }

        $view = Get-CompanySettingView -Name $Name
        return Resolve-M365AdminOutput -DefaultValue $view.Default -RawValue $view.Raw -Raw:$Raw -RawJson:$RawJson
    }
}