@{
    Definitions = @{
        # Company
        Theme = @{ Name = 'Theme'; Path = '/admin/api/Settings/company/theme/v2'; Method = 'Put' }
        Tile = @{ Name = 'Tile'; Path = '/admin/api/Settings/company/tile'; Method = 'Post' }
        HelpDesk = @{ Name = 'HelpDesk'; Path = '/admin/api/Settings/company/helpdesk'; Method = 'Post' }
        Profile = @{ Name = 'Profile'; Path = '/admin/api/Settings/company/profile'; Method = 'Post' }
        ReleaseTrack = @{ Name = 'ReleaseTrack'; Path = '/admin/api/Settings/company/releasetrack'; Method = 'Post' }
        SendFromAddress = @{ Name = 'SendFromAddress'; Path = '/admin/api/Settings/company/sendfromaddress'; Method = 'Post' }
        SupportIntegration = @{ Name = 'SupportIntegration'; Path = '/admin/api/supportRepository/my' }
        SharePointSiteCreationSources = @{ Name = 'SharePointSiteCreationSources'; Path = '/_api/SPO.Tenant/GetSPOSiteCreationSources' }
        SharePointInternalTenantSettings = @{ Name = 'SharePointInternalTenantSettings'; Path = '/_api/SPOInternalUseOnly.Tenant?$select=DefaultSharingLinkType,DefaultLinkPermission,MajorVersionLimit,ExpireVersionsAfterDays' }

        # People
        ProfileCardProperties = @{ Path = '/fd/peopleadminservice/{0}/profilecard/properties' }
        ConnectorProperties = @{ Path = '/fd/peopleadminservice/{0}/connectorProperties' }
        NamePronunciation = @{ Path = '/fd/peopleadminservice/{0}/settings/namePronunciation'; Method = 'Patch' }
        Pronouns = @{ Path = '/fd/peopleadminservice/{0}/settings/pronouns'; Method = 'Patch' }

        # Security and Microsoft 365 Groups
        ActivityBasedTimeout = @{ Path = '/admin/api/settings/security/activitybasedtimeout' }
        BaselineSecurityMode = @{ Path = '/admin/api/identitysecurity/securitydefaults'; Method = 'Patch' }
        BingDataCollection = @{ Path = '/admin/api/settings/security/bingdatacollection'; Method = 'Post' }
        CustomerLockbox = @{ Path = '/admin/api/Settings/security/tenantLockbox'; Method = 'Post' }
        DataAccess = @{ Path = '/admin/api/settings/security/dataaccess'; Method = 'Post' }
        GuestUserPolicy = @{ Path = '/admin/api/Settings/security/guestUserPolicy'; Method = 'Post' }
        MicrosoftGraphDataConnectApplications = @{ Path = '/admin/api/settings/apps/o365dataplan' }
        MultiFactorAuth = @{ Path = '/admin/api/settings/security/multifactorauth' }
        O365GuestUser = @{ Path = '/admin/api/settings/security/o365guestuser'; Method = 'Post' }
        PasswordExpirationPolicy = @{ Path = '/admin/api/Settings/security/passwordpolicy'; Method = 'Post' }
        PrivacyPolicy = @{ Path = '/admin/api/Settings/security/privacypolicy'; Method = 'Post' }
        SecuritySettings = @{ Path = '/admin/api/securitysettings/settings' }
        SecuritySettingsStatus = @{ Path = '/admin/api/securitysettings/settings/status' }
        SecuritySettingsOptIn = @{ Path = '/admin/api/securitysettings/optIn' }
        SelfServicePasswordReset = @{ Path = '/admin/api/tenant/AADLink' }
        OwnerlessGroupPolicy = @{ Path = "/fd/speedwayB2Service/v1.0/organizations('TID:{0}')/policy/ownerlessGroupPolicy" }

        # Apps and user-owned apps
        AutoClaimPolicy = @{ Path = '/fd/m365licensing/v1/policies/autoclaim'; Method = 'Post' }
        Bookings = @{ Path = '/admin/api/settings/apps/bookings'; Method = 'Post' }
        Briefing = @{ Path = '/admin/api/settings/apps/briefing' }
        CalendarSharing = @{ Path = '/admin/api/settings/apps/calendarsharing'; Method = 'Post' }
        Cortana = @{ Path = '/admin/api/settings/apps/cortana'; Method = 'Post' }
        DirectorySynchronization = @{ Path = '/admin/api/settings/apps/dirsync'; Method = 'Post' }
        Dynamics365ConnectionGraph = @{ Path = '/admin/api/settings/apps/dcg'; Method = 'Post' }
        Dynamics365CustomerVoice = @{ Path = '/admin/api/settings/apps/officeformspro'; Method = 'Post' }
        Dynamics365SalesInsights = @{ Path = '/admin/api/settings/apps/dci'; Method = 'Post' }
        DynamicsCrm = @{ Path = '/admin/api/settings/apps/dynamicscrm'; Method = 'Post' }
        EndUserCommunications = @{ Path = '/admin/api/settings/apps/EndUserCommunications'; Method = 'Post' }
        InAppPurchasesAllowed = @{ Path = '/admin/api/storesettings/iwpurchaseallowed' }
        Learning = @{ Path = '/admin/api/settings/apps/learning'; Method = 'Post' }
        LoopPolicy = @{ Path = '/admin/api/settings/apps/looppolicy'; Method = 'Post' }
        Mail = @{ Path = '/admin/api/settings/apps/mail'; Method = 'Post' }
        Microsoft365Groups = @{ Path = '/admin/api/settings/apps/m365groups' }
        Microsoft365OnTheWeb = @{ Path = '/admin/api/settings/apps/officeonline'; Method = 'Post'; ReadHeaderProfile = 'OfficeOnline' }
        MicrosoftForms = @{ Path = '/admin/api/settings/apps/officeforms'; Method = 'Post' }
        MicrosoftGraphDataConnect = @{ Path = '/admin/api/settings/apps/o365dataplan'; Method = 'Post' }
        MicrosoftTeams = @{ Path = '/admin/api/settings/apps/skypeteams'; Method = 'Post' }
        OfficeOnTheWebPolicies = @{ Path = '/fd/ocps/user/v1.0/web/policies' }
        OfficeScripts = @{ Path = '/admin/api/settings/apps/officescripts'; Method = 'Post' }
        Planner = @{ Path = '/admin/api/settings/apps/planner'; Method = 'Post' }
        Project = @{ Path = '/admin/api/settings/apps/projectonline'; Method = 'Post' }
        SharePoint = @{ Path = '/admin/api/settings/apps/sitessharing'; Method = 'Post' }
        Store = @{ Path = '/admin/api/settings/apps/store'; Method = 'Post' }
        Sway = @{ Path = '/admin/api/settings/apps/Sway'; Method = 'Post' }
        TeamsProvisioningCustomization = @{ Path = '/admin/api/TeamsProvisioning/Customization' }
        ToDo = @{ Path = '/admin/api/settings/apps/todo'; Method = 'Post' }
        UserOwnedAppsAndServices = @{ Path = '/admin/api/settings/apps/userownedapps'; Method = 'Post' }
        UserSoftware = @{ Path = '/admin/api/settings/apps/usersoftware'; Method = 'Post' }
        Whiteboard = @{ Path = '/admin/api/settings/apps/whiteboard'; Method = 'Post' }
        # The trial toggle takes a Boolean state in the write URL.
        LetUsersStartTrials = @{ Path = '/admin/api/storesettings/iwpurchase/{0}'; Method = 'Put' }
    }

    Aliases = @{
        Calendar = 'CalendarSharing'
        CustomThemes = 'Theme'
        CustomTilesForApps = 'Tile'
        GuestAccess = 'O365GuestUser'
        HelpAndSupportQueryCollection = 'BingDataCollection'
        HelpDeskInformation = 'HelpDesk'
        IdleSessionTimeout = 'ActivityBasedTimeout'
        MicrosoftCommunicationToUsers = 'EndUserCommunications'
        MicrosoftLoop = 'LoopPolicy'
        O365DataPlan = 'MicrosoftGraphDataConnect'
        OfficeForms = 'MicrosoftForms'
        OfficeFormsPro = 'Dynamics365CustomerVoice'
        OfficeOnline = 'Microsoft365OnTheWeb'
        OrganizationInformation = 'Profile'
        PasswordPolicy = 'PasswordExpirationPolicy'
        PrivacyProfile = 'PrivacyPolicy'
        PrivilegedAccess = 'CustomerLockbox'
        ReleasePreferences = 'ReleaseTrack'
        SecurityDefaults = 'BaselineSecurityMode'
        SendEmailNotificationsFromYourDomain = 'SendFromAddress'
        Sharing = 'GuestUserPolicy'
        SitesSharing = 'SharePoint'
        SkypeTeams = 'MicrosoftTeams'
        StoreAccess = 'Store'
        TenantLockbox = 'CustomerLockbox'
        VivaLearning = 'Learning'
    }
}
