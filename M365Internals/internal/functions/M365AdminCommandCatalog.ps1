function Get-M365AdminCommandCatalogGroupDefinitions {
    <#
    .SYNOPSIS
        Returns the canonical functional command-catalog groups for M365Internals.

    .DESCRIPTION
        Provides the canonical functional group metadata used to organize the public M365Internals
        command catalog in runtime discovery and generated documentation.

    .EXAMPLE
        Get-M365AdminCommandCatalogGroupDefinitions

        Returns the ordered set of functional catalog groups and their descriptions.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns the complete set of command catalog group definitions.')]
    [CmdletBinding()]
    [OutputType([object[]])]
    param ()

    process {
        return @(
            [pscustomobject]@{
                Name = 'Authentication'
                Title = 'Authentication'
                Description = 'Use Connect-M365Portal for sign-in and session reuse. Connect-M365PortalBy* commands forward existing scripts to the same flows.'
                Order = 10
            }
            [pscustomobject]@{
                Name = 'AgentsAndCopilot'
                Title = 'Agents & Copilot'
                Description = 'Agent inventory, policy, tool, and Copilot management surfaces.'
                Order = 20
            }
            [pscustomobject]@{
                Name = 'BillingAndLicenses'
                Title = 'Billing and licenses'
                Description = 'Billing and licensing reads from the Microsoft 365 admin center.'
                Order = 25
            }
            [pscustomobject]@{
                Name = 'OrgSettingsAndWorkloads'
                Title = 'Org Settings & Workloads'
                Description = 'Org settings, workload settings, and workload-specific configuration cmdlets.'
                Order = 30
            }
            [pscustomobject]@{
                Name = 'SearchReportsAndInsights'
                Title = 'Search, Reports & Insights'
                Description = 'Search, reporting, recommendations, and insights-focused read surfaces.'
                Order = 40
            }
            [pscustomobject]@{
                Name = 'TenantUsersAndRelationships'
                Title = 'Tenant, Users & Relationships'
                Description = 'Tenant, user, group, domain, partner, and relationship management surfaces.'
                Order = 50
            }
            [pscustomobject]@{
                Name = 'PlatformAndUtilities'
                Title = 'Platform & Utilities'
                Description = 'Navigation, shell, feature, bootstrap, and supporting platform metadata.'
                Order = 60
            }
            [pscustomobject]@{
                Name = 'WriteOperations'
                Title = 'Write Operations'
                Description = 'State-changing cmdlets that post, put, or patch admin-center settings.'
                Order = 70
            }
            [pscustomobject]@{
                Name = 'AdvancedAccess'
                Title = 'Advanced Access'
                Description = 'Low-level REST access helpers for authenticated admin-center requests.'
                Order = 80
            }
        )
    }
}

function Get-M365AdminCommandCatalogGroupName {
    <#
    .SYNOPSIS
        Resolves the functional command-catalog group for a public M365Internals cmdlet.

    .DESCRIPTION
        Maps a public command name to the canonical functional command-catalog group used by the
        runtime discovery cmdlet and the generated README command index.

    .PARAMETER CmdletName
        The public cmdlet name to classify.

    .EXAMPLE
        Get-M365AdminCommandCatalogGroupName -CmdletName 'Get-M365AdminAppSetting'

        Returns the functional group key for the specified public cmdlet.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory)]
        [string]$CmdletName
    )

    process {
        switch -Regex ($CmdletName) {
            '^Connect-M365Portal|^Disconnect-M365Portal$' { return 'Authentication' }
            '^Set-M365Admin' { return 'WriteOperations' }
            '^Invoke-M365AdminRestMethod$' { return 'AdvancedAccess' }
            '^Get-M365AdminNeptune' { return 'BillingAndLicenses' }
            'Agent|Copilot' { return 'AgentsAndCopilot' }
            'AppEnvironmentGroup|AppSetting|Bookings|BrandCenter|CompanySetting|ContentUnderstandingSetting|IntegratedAppSetting|ManagedApp|Microsoft365BackupSetting|Microsoft365GroupSetting|Microsoft365InstallationOption|MicrosoftEdgeSetting|PayAsYouGoService|PeopleSetting|SecuritySetting|SelfServicePurchaseSetting|Service|UserOwnedAppSetting|VivaSetting' {
                return 'OrgSettingsAndWorkloads'
            }
            'SearchAndIntelligenceSetting|SearchSetting|ReportSetting|Recommendation|EnhancedRestoreStatus' {
                return 'SearchReportsAndInsights'
            }
            'Domain|Group|IntuneDevice|PartnerClient|PartnerRelationship|TenantRelationship|TenantSetting|UserSetting' {
                return 'TenantUsersAndRelationships'
            }
            'CommandCatalog|DirectorySyncError|Feature|HomeData|Navigation|ShellInfo' {
                return 'PlatformAndUtilities'
            }
            default {
                return 'PlatformAndUtilities'
            }
        }
    }
}
