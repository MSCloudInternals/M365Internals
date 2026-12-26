function Get-M365AdminAppSettingPath {
    <#
    .SYNOPSIS
        Resolves the admin-center path for an app setting name.

    .DESCRIPTION
        Maps app settings and user-owned app settings to their admin center paths.
        Each public command validates its own supported names.

    .PARAMETER Name
        The app setting name to resolve.

    .EXAMPLE
        Get-M365AdminAppSettingPath -Name Bookings

        Returns the Bookings app settings endpoint path.
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('AutoClaimPolicy', 'Bookings', 'Briefing', 'Calendar', 'CalendarSharing', 'Cortana', 'DirectorySynchronization', 'Dynamics365ConnectionGraph', 'Dynamics365CustomerVoice', 'Dynamics365SalesInsights', 'DynamicsCrm', 'EndUserCommunications', 'InAppPurchasesAllowed', 'Learning', 'LoopPolicy', 'Mail', 'Microsoft365Groups', 'Microsoft365OnTheWeb', 'MicrosoftCommunicationToUsers', 'MicrosoftForms', 'MicrosoftGraphDataConnect', 'MicrosoftLoop', 'MicrosoftTeams', 'O365DataPlan', 'OfficeForms', 'OfficeFormsPro', 'OfficeOnline', 'OfficeOnTheWebPolicies', 'OfficeScripts', 'Planner', 'Project', 'SharePoint', 'SitesSharing', 'SkypeTeams', 'Store', 'StoreAccess', 'Sway', 'TeamsProvisioningCustomization', 'ToDo', 'UserOwnedAppsAndServices', 'UserSoftware', 'VivaLearning', 'Whiteboard')]
        [string]$Name
    )

    process {
        switch ($Name) {
            'AutoClaimPolicy' { '/fd/m365licensing/v1/policies/autoclaim' }
            'Bookings' { '/admin/api/settings/apps/bookings' }
            'Briefing' { '/admin/api/settings/apps/briefing' }
            'Calendar' { '/admin/api/settings/apps/calendarsharing' }
            'CalendarSharing' { '/admin/api/settings/apps/calendarsharing' }
            'Cortana' { '/admin/api/settings/apps/cortana' }
            'DirectorySynchronization' { '/admin/api/settings/apps/dirsync' }
            'Dynamics365ConnectionGraph' { '/admin/api/settings/apps/dcg' }
            'Dynamics365CustomerVoice' { '/admin/api/settings/apps/officeformspro' }
            'Dynamics365SalesInsights' { '/admin/api/settings/apps/dci' }
            'DynamicsCrm' { '/admin/api/settings/apps/dynamicscrm' }
            'EndUserCommunications' { '/admin/api/settings/apps/EndUserCommunications' }
            'MicrosoftCommunicationToUsers' { '/admin/api/settings/apps/EndUserCommunications' }
            'InAppPurchasesAllowed' { '/admin/api/storesettings/iwpurchaseallowed' }
            'Learning' { '/admin/api/settings/apps/learning' }
            'LoopPolicy' { '/admin/api/settings/apps/looppolicy' }
            'MicrosoftLoop' { '/admin/api/settings/apps/looppolicy' }
            'Mail' { '/admin/api/settings/apps/mail' }
            'Microsoft365Groups' { '/admin/api/settings/apps/m365groups' }
            'Microsoft365OnTheWeb' { '/admin/api/settings/apps/officeonline' }
            'MicrosoftForms' { '/admin/api/settings/apps/officeforms' }
            'MicrosoftGraphDataConnect' { '/admin/api/settings/apps/o365dataplan' }
            'O365DataPlan' { '/admin/api/settings/apps/o365dataplan' }
            'OfficeForms' { '/admin/api/settings/apps/officeforms' }
            'OfficeFormsPro' { '/admin/api/settings/apps/officeformspro' }
            'OfficeOnline' { '/admin/api/settings/apps/officeonline' }
            'OfficeOnTheWebPolicies' { '/fd/ocps/user/v1.0/web/policies' }
            'OfficeScripts' { '/admin/api/settings/apps/officescripts' }
            'Planner' { '/admin/api/settings/apps/planner' }
            'Project' { '/admin/api/settings/apps/projectonline' }
            'SharePoint' { '/admin/api/settings/apps/sitessharing' }
            'SitesSharing' { '/admin/api/settings/apps/sitessharing' }
            'MicrosoftTeams' { '/admin/api/settings/apps/skypeteams' }
            'SkypeTeams' { '/admin/api/settings/apps/skypeteams' }
            'TeamsProvisioningCustomization' { '/admin/api/TeamsProvisioning/Customization' }
            'ToDo' { '/admin/api/settings/apps/todo' }
            'UserOwnedAppsAndServices' { '/admin/api/settings/apps/userownedapps' }
            { $_ -in 'Store', 'StoreAccess' } { '/admin/api/settings/apps/store' }
            'Sway' { '/admin/api/settings/apps/Sway' }
            'UserSoftware' { '/admin/api/settings/apps/usersoftware' }
            'VivaLearning' { '/admin/api/settings/apps/learning' }
            'Whiteboard' { '/admin/api/settings/apps/whiteboard' }
        }
    }
}
