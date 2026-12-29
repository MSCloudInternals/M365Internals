function Get-M365AdminAppSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center app settings.

    .DESCRIPTION
        Reads app settings from the Microsoft 365 admin center. Request Briefing or
        Microsoft365Groups by name. Both are read-only and excluded from All.

    .PARAMETER Name
        The app settings payload to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the underlying admin-center payload without applying any additional shaping.

    .PARAMETER RawJson
        Returns the raw app settings payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminAppSetting -Name Bookings

        Retrieves the Bookings admin settings payload.

    .OUTPUTS
        Object
        Returns the selected app settings payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('All', 'Bookings', 'Briefing', 'Calendar', 'CalendarSharing', 'Cortana', 'DirectorySynchronization', 'Dynamics365ConnectionGraph', 'Dynamics365CustomerVoice', 'Dynamics365SalesInsights', 'DynamicsCrm', 'EndUserCommunications', 'Learning', 'LoopPolicy', 'Mail', 'Microsoft365Groups', 'Microsoft365OnTheWeb', 'MicrosoftCommunicationToUsers', 'MicrosoftForms', 'MicrosoftGraphDataConnect', 'MicrosoftLoop', 'MicrosoftTeams', 'O365DataPlan', 'OfficeForms', 'OfficeFormsPro', 'OfficeOnline', 'OfficeOnTheWebPolicies', 'OfficeScripts', 'Planner', 'Project', 'SharePoint', 'SitesSharing', 'SkypeTeams', 'Store', 'Sway', 'TeamsProvisioningCustomization', 'ToDo', 'UserOwnedAppsAndServices', 'UserSoftware', 'VivaLearning', 'Whiteboard')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $bypassCache = $Force.IsPresent
        $allNames = @(
            'Bookings',
            'CalendarSharing',
            'Cortana',
            'DirectorySynchronization',
            'Dynamics365ConnectionGraph',
            'Dynamics365CustomerVoice',
            'Dynamics365SalesInsights',
            'DynamicsCrm',
            'EndUserCommunications',
            'Learning',
            'LoopPolicy',
            'Mail',
            'Microsoft365OnTheWeb',
            'MicrosoftForms',
            'MicrosoftGraphDataConnect',
            'MicrosoftTeams',
            'OfficeScripts',
            'Planner',
            'Project',
            'SharePoint',
            'Sway',
            'ToDo',
            'UserOwnedAppsAndServices',
            'UserSoftware',
            'Whiteboard'
        )

        function Get-AppSettingView {
            param (
                [Parameter(Mandatory)]
                [string]$Name
            )

            $definition = Get-M365AdminSettingDefinition -Name $Name
            $headers = if ($Name -in 'Microsoft365OnTheWeb', 'OfficeOnline') {
                Get-M365PortalContextHeaders -Context OfficeOnline
            }
            try {
                $rawResult = Get-M365AdminPortalData -Path $definition.Path -CacheKey "M365AdminAppSetting:$Name" -Headers $headers -Force:$bypassCache
            }
            catch {
                $fallbackNames = @('Dynamics365ConnectionGraph', 'Dynamics365SalesInsights', 'OfficeScripts', 'UserOwnedAppsAndServices')
                $isUnavailableStatus = $_.Exception.Message -match '\b(?:HTTP (?:400|404) \(|400 \(Bad Request\)|404 \(Not Found\))'
                $isOptInNotFound = $Name -in 'Briefing', 'Microsoft365Groups' -and
                    (Get-M365SafeFailureDetail -Message $_.Exception.Message) -match '^HTTP 404\b'
                if (-not ($isOptInNotFound -or ($Name -in $fallbackNames -and $isUnavailableStatus))) {
                    throw
                }
                $rawResult = New-M365AdminUnavailableResultFromError -Name $Name -Area 'app setting surface' -DefaultDescription 'This app setting endpoint currently does not return a usable payload in the current tenant.' -ErrorMessage $_.Exception.Message
            }

            $defaultResult = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.AppSetting.{0}" -f $Name) -Category 'App settings' -ItemName $Name -Endpoint $definition.Path

            return [pscustomobject]@{
                Name = $Name
                Path = $definition.Path
                Raw = $rawResult
                Default = $defaultResult
            }
        }

        if ($Name -eq 'All') {
            $rawResults = [ordered]@{}
            $defaultResults = [ordered]@{}

            foreach ($itemName in $allNames) {
                $view = Get-AppSettingView -Name $itemName
                $rawResults[$itemName] = $view.Raw
                $defaultResults[$itemName] = $view.Default
            }

            $result = New-M365AdminResultBundle -TypeName 'M365Admin.AppSetting' -Category 'App settings' -Items $defaultResults -RawData ([pscustomobject]$rawResults)
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue ([pscustomobject]$rawResults) -Raw:$Raw -RawJson:$RawJson
        }

        $view = Get-AppSettingView -Name $Name
        return Resolve-M365AdminOutput -DefaultValue $view.Default -RawValue $view.Raw -Raw:$Raw -RawJson:$RawJson
    }
}
