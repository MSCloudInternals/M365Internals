@{

    RootModule        = 'M365Internals.psm1'

    ModuleVersion     = '0.3.0'

    PowerShellVersion = '7.6'

    GUID              = '2f16c0f4-7064-4f0c-b296-24df7f12f0c1'

    Author            = 'Nathan McNulty'

    CompanyName       = 'Community Contributors'

    Copyright         = 'Copyright (c) 2025 Fabian & Nathan, 2026 MSCloudInternals. MIT license.'

    Description       = 'Inspect Microsoft 365 tenant settings, service health, licensing and reports, and preview supported configuration changes. Uses unofficial Microsoft 365 admin center APIs.'

    FormatsToProcess  = @('M365Internals.Format.ps1xml')
    CmdletsToExport   = @()
    AliasesToExport   = @()
    VariablesToExport = @()
    FunctionsToExport = @(
        'Connect-M365Portal',
        'Connect-M365PortalByBrowser',
        'Connect-M365PortalByCredential',
        'Connect-M365PortalByEstsCookie',
        'Connect-M365PortalByPhoneSignIn',
        'Connect-M365PortalBySoftwarePasskey',
        'Connect-M365PortalBySSO',
        'Connect-M365PortalByTemporaryAccessPass',
        'Disconnect-M365Portal',
        'Get-M365AdminAgent',
        'Get-M365AdminAgentFrontierAccess',
        'Get-M365AdminAgentOverview',
        'Get-M365AdminAgentSetting',
        'Get-M365AdminAgentTool',
        'Get-M365AdminAppEnvironmentGroup',
        'Get-M365AdminAppSetting',
        'Get-M365AdminBillingSetting',
        'Get-M365AdminBookingsSetting',
        'Get-M365AdminBrandCenterSetting',
        'Get-M365AdminCommandCatalog',
        'Get-M365AdminCompanySetting',
        'Get-M365AdminContentUnderstandingSetting',
        'Get-M365AdminCopilotBillingUsage',
        'Get-M365AdminCopilotConnector',
        'Get-M365AdminCopilotCreditCost',
        'Get-M365AdminCopilotOverview',
        'Get-M365AdminCopilotPinPolicy',
        'Get-M365AdminCopilotPrompt',
        'Get-M365AdminCopilotPromptReport',
        'Get-M365AdminCopilotSetting',
        'Get-M365AdminDirectorySyncError',
        'Get-M365AdminDomain',
        'Get-M365AdminEdgeSiteList',
        'Get-M365AdminEnhancedRestoreStatus',
        'Get-M365AdminFeature',
        'Get-M365AdminGroup',
        'Get-M365AdminHealth',
        'Get-M365AdminHomeData',
        'Get-M365AdminIntegratedAppSetting',
        'Get-M365AdminIntuneDevice',
        'Get-M365AdminManagedApp',
        'Get-M365AdminMicrosoft365BackupSetting',
        'Get-M365AdminMicrosoft365GroupSetting',
        'Get-M365AdminMicrosoft365InstallationOption',
        'Get-M365AdminMicrosoftEdgeSetting',
        'Get-M365AdminNavigation',
        'Get-M365AdminNeptuneConfigurationPlan',
        'Get-M365AdminNeptuneCreditRequest',
        'Get-M365AdminNotification',
        'Get-M365AdminPartnerClient',
        'Get-M365AdminPartnerRelationship',
        'Get-M365AdminPayAsYouGoService',
        'Get-M365AdminPeopleSetting',
        'Get-M365AdminRecommendation',
        'Get-M365AdminReportSetting',
        'Get-M365AdminSearchAndIntelligenceSetting',
        'Get-M365AdminSearchSetting',
        'Get-M365AdminSecuritySetting',
        'Get-M365AdminSelfServicePurchaseSetting',
        'Get-M365AdminService',
        'Get-M365AdminShellInfo',
        'Get-M365AdminSupportSetting',
        'Get-M365AdminTenantRelationship',
        'Get-M365AdminTenantSetting',
        'Get-M365AdminUserOwnedAppSetting',
        'Get-M365AdminUserSetting',
        'Get-M365AdminVivaSetting',
        'Get-M365PortalConnectionStatus',
        'Get-M365PowerPlatformEnvironment',
        'Get-M365PowerPlatformRuleBasedPolicy',
        'Invoke-M365AdminRestMethod',
        'Set-M365AdminAgentFrontierAccess',
        'Set-M365AdminAppSetting',
        'Set-M365AdminCompanySetting',
        'Set-M365AdminCopilotConnector',
        'Set-M365AdminCopilotPinPolicy',
        'Set-M365AdminMicrosoft365GroupSetting',
        'Set-M365AdminPeopleSetting',
        'Set-M365AdminSecuritySetting',
        'Set-M365AdminUserOwnedAppSetting',
        'Set-M365DataCachePolicy',
        'Test-M365AdminCopilotPromptImport',
        'Test-M365PortalIdentity'
    )

    PrivateData       = @{

        PSData = @{

            Tags         = @('M365', 'Microsoft365', 'AdminCenter', 'PowerShell', 'Community')

            LicenseUri   = 'https://github.com/MSCloudInternals/M365Internals/blob/main/LICENSE'

            ProjectUri   = 'https://github.com/MSCloudInternals/M365Internals'

            ReleaseNotes = 'Version 0.3.0 requires PowerShell 7.6 or later. Get-M365AdminSupportSetting reads seven support views. Get-M365AdminBillingSetting accepts -NextLink for CloudLicensingAllotments. Get-M365AdminPayAsYouGoService reports Telemetry metadata without posting events. Set-M365DataCachePolicy controls the data cache across tenants in this module instance. All data now defaults to 15 minutes, up from 5 for HomeData. Use -Minutes 0 to disable data caching or -Reset to restore 15 minutes. Deadlines use UTC. Guarded reads throw if the connection changes. Check scripts expecting null or a scalar because settings sections can now retain empty or single-item arrays. Get-M365AdminCommandCatalog accepts pipeline names and lists selectors and preview support. Windows SSO can show the matching shell UPN in place of an opaque label. Verify identity with Test-M365PortalIdentity. Disconnect-M365Portal clears local session data without signing out of the browser. Preview writes with -WhatIf. Earlier steps can persist after a later failure. Undocumented APIs and availability vary by tenant and permissions.'

        }

    }

}
