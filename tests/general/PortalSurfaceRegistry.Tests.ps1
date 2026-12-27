Describe 'Portal surface registry' {
    BeforeAll {
        $repoRoot = (Resolve-Path (Join-Path $global:testroot '..')).Path
        . (Join-Path $repoRoot 'build\PortalSurfaceRegistry.ps1')
    }

    It 'loads the canonical registry with the seeded browser plans' {
        $registry = Get-PortalSurfaceRegistry -RepositoryRoot $repoRoot

        $registry.SchemaVersion | Should -Be 2
        @($registry.PlaywrightPlans.Id) | Should -Contain 'settings-browser'
        @($registry.PlaywrightPlans.Id) | Should -Contain 'agent-copilot-browser'
        @($registry.DiscoveryRoutes.Route) | Should -Contain '#/MicrosoftSearch'
        @($registry.InteractiveSurfaces.Id) | Should -Contain 'search-account-linking'
        @($registry.WriteProbePlans.Id) | Should -Contain 'settings-write-probes'
        @($registry.WriteProbePlans.Id) | Should -Contain 'agent-copilot-write-probes'
    }

    It 'passes registry lint validation for the seeded metadata' {
        $issues = Test-PortalSurfaceRegistry -RepositoryRoot $repoRoot

        $issues | Should -BeNullOrEmpty
    }

    Context 'Mapping path and query placeholders' {
        BeforeEach {
            $mapping = [pscustomobject]@{
                Cmdlet = 'Get-SyntheticReport'
                ApiUri = 'https://admin.cloud.microsoft/reports?kind={ReportKind}&limit=2&sort={SortBy}'
                Parameters = [pscustomobject]@{ ReportKind = 'query:kind'; SortBy = 'query:sort' }
            }
            $registry = [pscustomobject]@{
                CmdletMappingOverrides = @()
                HeaderProfiles = [pscustomobject]@{}
                TrackedPrefixes = @()
                PlaywrightPlans = @()
                InteractiveSurfaces = @()
                DiscoveryRoutes = @()
            }
            $registry.CmdletMappingOverrides += $mapping
        }

        It 'accepts declared query values without changing the mapping' {
            $originalUri = $mapping.ApiUri
            Test-PortalSurfaceRegistry -Registry $registry | Should -BeNullOrEmpty
            $mapping.ApiUri | Should -BeExactly $originalUri
        }

        It 'accepts complete route segments alongside a bound query without changing the mapping' {
            $mapping.ApiUri = 'https://admin.cloud.microsoft/{ProductId}/reports/{StreamId}?kind={ReportKind}'
            $mapping.Parameters = [pscustomobject]@{ ProductId = 'route:ProductId'; StreamId = 'route:StreamId'; ReportKind = 'query:kind' }
            $originalUri = $mapping.ApiUri

            Test-PortalSurfaceRegistry -Registry $registry | Should -BeNullOrEmpty
            $mapping.ApiUri | Should -BeExactly $originalUri
        }

        It 'rejects <Scenario> for a path segment' -ForEach @(
            @{ Scenario = 'an undeclared parameter'; Bindings = @{} }
            @{ Scenario = 'a different parameter case'; Bindings = @{ productId = 'route:ProductId' } }
            @{ Scenario = 'a different route name'; Bindings = @{ ProductId = 'route:Other' } }
            @{ Scenario = 'a different route case'; Bindings = @{ ProductId = 'route:productId' } }
            @{ Scenario = 'a different binding prefix case'; Bindings = @{ ProductId = 'Route:ProductId' } }
            @{ Scenario = 'a query binding'; Bindings = @{ ProductId = 'query:ProductId' } }
            @{ Scenario = 'a non-string binding'; Bindings = @{ ProductId = @('route:ProductId') } }
        ) {
            $mapping.ApiUri = 'https://admin.cloud.microsoft/products/{ProductId}'
            $mapping.Parameters = $Bindings
            $issues = @(Test-PortalSurfaceRegistry -Registry $registry)
            $issues | Should -HaveCount 1
            $issues[0].Code | Should -BeExactly 'UnknownPlaceholder'
        }

        It 'rejects route placeholder reuse in <Scenario>' -ForEach @(
            @{ Scenario = 'the entire host'; Uri = 'https://{ProductId}/products/{ProductId}' }
            @{ Scenario = 'a subdomain'; Uri = 'https://{ProductId}.example.org/products/{ProductId}' }
            @{ Scenario = 'a prefixed segment'; Uri = 'https://admin.cloud.microsoft/{ProductId}/item-{ProductId}' }
            @{ Scenario = 'a suffixed segment'; Uri = 'https://admin.cloud.microsoft/{ProductId}/{ProductId}.json' }
            @{ Scenario = 'a query value'; Uri = 'https://admin.cloud.microsoft/{ProductId}?id={ProductId}' }
            @{ Scenario = 'a query path'; Uri = 'https://admin.cloud.microsoft/{ProductId}?next=/{ProductId}/' }
            @{ Scenario = 'a fragment'; Uri = 'https://admin.cloud.microsoft/{ProductId}#/{ProductId}/' }
        ) {
            $mapping.ApiUri = $Uri
            $mapping.Parameters = @{ ProductId = 'route:ProductId' }
            $issues = @(Test-PortalSurfaceRegistry -Registry $registry)
            $issues | Should -HaveCount 1
            $issues[0].Code | Should -BeExactly 'UnknownPlaceholder'
            $issues[0].Location | Should -BeExactly 'CmdletMappingOverrides/Get-SyntheticReport'
        }

        It 'keeps route bindings local to the path of their own mapping' {
            $mapping.ApiUri = 'https://admin.cloud.microsoft/products/{ProductId}'
            $mapping.Parameters = @{ ProductId = 'route:ProductId'; Name = 'fixed:{ProductId}' }
            $registry.CmdletMappingOverrides += [pscustomobject]@{
                Cmdlet = 'Get-OtherReport'
                ApiUri = $mapping.ApiUri
            }

            $issues = @(Test-PortalSurfaceRegistry -Registry $registry)
            $issues | Should -HaveCount 2
            $issues.Location | Should -Contain 'CmdletMappingOverrides/Get-SyntheticReport'
            $issues.Location | Should -Contain 'CmdletMappingOverrides/Get-OtherReport'
        }

        It 'rejects <Scenario> even with a declared query parameter' -ForEach @(
            @{ Scenario = 'an undeclared parameter'; Suffix = '?kind={Undeclared}' }
            @{ Scenario = 'a different query key'; Suffix = '?other={ReportKind}' }
            @{ Scenario = 'a partial value'; Suffix = '?kind=prefix{ReportKind}' }
            @{ Scenario = 'a query key placeholder'; Suffix = '?{ReportKind}=value' }
            @{ Scenario = 'a path placeholder'; Suffix = '/{ReportKind}?limit=1' }
            @{ Scenario = 'a fragment resembling a query'; Suffix = '?kind={ReportKind}#section' }
        ) {
            $mapping.ApiUri = "https://admin.cloud.microsoft/reports$Suffix&kind={ReportKind}"
            $issues = @(Test-PortalSurfaceRegistry -Registry $registry)
            $issues | Should -HaveCount 1
            $issues[0].Code | Should -BeExactly 'UnknownPlaceholder'
            $issues[0].Location | Should -BeExactly 'CmdletMappingOverrides/Get-SyntheticReport'
        }

        It 'rejects a non-query binding and reuse in another field, mapping or registry section' {
            $mapping.Parameters.SortBy = 'fixed:sort'
            $mapping | Add-Member -NotePropertyName MatchBodyIncludes -NotePropertyValue @('{ReportKind}')
            $registry.CmdletMappingOverrides += [pscustomobject]@{
                Cmdlet = 'Get-OtherReport'
                ApiUri = 'https://admin.cloud.microsoft/other?kind={ReportKind}'
            }
            $registry.HeaderProfiles = [pscustomobject]@{ Sample = @{ Label = '{ReportKind}' } }

            $issues = @(Test-PortalSurfaceRegistry -Registry $registry)
            $issues | Should -HaveCount 4
            @($issues | Where-Object Code -ne 'UnknownPlaceholder') | Should -BeNullOrEmpty
            @($issues | Where-Object Location -eq 'CmdletMappingOverrides/Get-SyntheticReport') | Should -HaveCount 2
            $issues.Location | Should -Contain 'CmdletMappingOverrides/Get-OtherReport'
            $issues.Location | Should -Contain 'HeaderProfiles/Sample'
        }
    }

    It 'generates a settings browser plan with resolved placeholders and expansion values' {
        $tenantId = '11111111-1111-1111-1111-111111111111'
        $subscriptionId = '22222222-2222-2222-2222-222222222222'
        $plan = New-PortalSurfaceBrowserCapturePlan -RepositoryRoot $repoRoot -PlanIds 'settings-browser' -TenantId $tenantId -DefaultHeaders @{ AjaxSessionKey = 'ajax-key' } -ExpansionValues @{
            AzureSubscriptionIds = @($subscriptionId)
        }
        $officeOnline = $plan.Requests.AppSettings | Where-Object Name -eq 'OfficeOnline'
        $brandCenter = $plan.Requests.BrandCenter | Where-Object Name -eq 'Configuration'
        $backupBillingFeature = $plan.Requests.Microsoft365Backup | Where-Object Name -eq 'BillingFeature'
        $backupGraph = $plan.Requests.Microsoft365Backup | Where-Object Name -eq 'EnhancedRestoreStatus'

        $plan.TenantId | Should -Be $tenantId
        $plan.DefaultHeaders.AjaxSessionKey | Should -Be 'ajax-key'
        ($plan.Requests.Microsoft365Backup | Where-Object Name -eq "AzureSubscriptionPermissions:$subscriptionId").Path | Should -Be "/admin/api/syntexbilling/azureSubscriptions/$subscriptionId/permissions"
        ($plan.Requests.Search | Where-Object Name -eq 'Qnas').Headers.'x-adminapp-request' | Should -Be '/MicrosoftSearch'
        $officeOnline.Headers.'x-adminapp-request' | Should -Be '/Settings/Services/:/Settings/L1/OfficeOnline'
        $officeOnline.Headers.'x-ms-mac-appid' | Should -Be '3fda709f-4f6c-4ba7-8da3-b3d031a4d675'
        $brandCenter.Headers.'x-ms-mac-target-app' | Should -Be 'SPO'
        $brandCenter.Headers.'x-ms-mac-appid' | Should -Be '9f8918eb-b2b7-4b90-b5bd-86b38f6d4d23'
        $backupBillingFeature.Headers.'x-adminapp-request' | Should -Be '/Settings/enhancedRestore'
        $backupBillingFeature.Headers.'x-ms-mac-appid' | Should -Be '08a68b73-8058-4c59-8bd5-7b6833e2af21'
        $backupGraph.Headers.'x-ms-mac-target-app' | Should -Be 'Graph'
        $backupGraph.Headers.'x-ms-mac-version' | Should -Be 'host-mac_2026.4.2.8'
    }

    It 'generates an agent and copilot browser plan with resolved Purview headers' {
        $tenantId = '11111111-1111-1111-1111-111111111111'
        $plan = New-PortalSurfaceBrowserCapturePlan -RepositoryRoot $repoRoot -PlanIds 'agent-copilot-browser' -TenantId $tenantId
        $aiBaselineSummary = $plan.Requests.Copilot | Where-Object Name -eq 'AIBaselineSummary'

        $aiBaselineSummary.Headers.tenantid | Should -Be $tenantId
        $aiBaselineSummary.Headers.'x-tid' | Should -Be $tenantId
    }

    It 'rejects <Scenario> before emitting a discovery plan' -ForEach @(
        @{ Scenario = 'an unknown plan ID'; PlanIds = @('unknown-browser'); ErrorMessage = "Unknown discovery plan ID(s): 'unknown-browser'." }
        @{ Scenario = 'unknown plan IDs mixed with a valid ID'; PlanIds = @('unknown-browser', 'settings-browser', 'missing-browser'); ErrorMessage = "Unknown discovery plan ID(s): 'unknown-browser', 'missing-browser'." }
    ) {
        $plans = [System.Collections.Generic.List[object]]::new()

        {
            New-PortalSurfaceDiscoveryPlan -RepositoryRoot $repoRoot -PlanIds $PlanIds | ForEach-Object { $plans.Add($_) }
        } | Should -Throw -ExpectedMessage $ErrorMessage

        $plans.Count | Should -Be 0
    }

    It 'produces discovery templates without resolving route placeholders away' {
        $discoveryPlan = New-PortalSurfaceDiscoveryPlan -RepositoryRoot $repoRoot -PlanIds @('settings-browser', 'agent-copilot-browser') -TenantId '11111111-1111-1111-1111-111111111111'
        $knownBackupPermission = $discoveryPlan.KnownRequests | Where-Object Name -eq 'AzureSubscriptionPermissions:{AzureSubscriptionId}'
        $searchRoute = $discoveryPlan.Routes | Where-Object Name -eq 'SearchAndIntelligence'

        $discoveryPlan.TrackedPrefixes | Should -Contain '/fd/'
        $knownBackupPermission.PathTemplate | Should -Be '/admin/api/syntexbilling/azureSubscriptions/{AzureSubscriptionId}/permissions'
        $searchRoute.Metadata.DisplayName | Should -Be 'Search & intelligence'
        $searchRoute.Metadata.Workload | Should -Be 'Search'
        @($searchRoute.Interactions).Count | Should -Be 3
        $searchRoute.Interactions[0].Action | Should -Be 'WaitForText'
        @($searchRoute.Interactions.Action) | Should -Contain 'ClickText'
    }

    It 'omits Connectors navigation while preserving other routes and request metadata in <Scope> discovery' -ForEach @(
        @{ Scope = 'filtered'; PlanParameters = @{ PlanIds = 'agent-copilot-browser' } }
        @{ Scope = 'unfiltered'; PlanParameters = @{} }
    ) {
        $plan = New-PortalSurfaceDiscoveryPlan -RepositoryRoot $repoRoot @PlanParameters

        @($plan.Routes.Route) | Should -Not -Contain '#/copilot/connectors'
        $connectorClicks = $plan.Routes.Interactions | Where-Object {
            $_.Action -like 'Click*' -and ($_.Label, $_.Text, $_.Name, $_.Selector -match 'connectors')
        }
        $connectorClicks | Should -BeNullOrEmpty

        $overview = $plan.Routes | Where-Object Name -eq 'CopilotOverview'
        $overview.Route | Should -BeExactly '#/copilot/overview'
        @($overview.Interactions.Text) | Should -Contain 'Manage cost'
        @($plan.Routes.Route) | Should -Contain '#/copilot/managecost'
        ($plan.KnownRequests | Where-Object Name -eq 'AIBaselineSummary').PathTemplate |
            Should -BeExactly '/fd/purview/apiproxy/cpm/v1.0/Tenant/AIBaselineSummary'
    }

    It 'omits All agents Registry navigation from <Scope> discovery' -ForEach @(
        @{ Scope = 'filtered'; PlanParameters = @{ PlanIds = 'agent-copilot-browser' } }
        @{ Scope = 'unfiltered'; PlanParameters = @{} }
    ) {
        $plan = New-PortalSurfaceDiscoveryPlan -RepositoryRoot $repoRoot @PlanParameters

        @($plan.Routes.Route) | Should -Not -Contain '#/agents/all'
        $registryClicks = $plan.Routes.Interactions | Where-Object {
            $_.Action -like 'Click*' -and (
                $_.Text, $_.Name -contains 'All agents' -or
                $_.Selector -match '#/agents/all(?![\w/-])'
            )
        }
        $registryClicks | Should -BeNullOrEmpty

        @($plan.Routes.Route) | Should -Contain '#/agents/all/map'
        @($plan.Routes.Route) | Should -Contain '#/agents/all/requested'
        @($plan.Routes.Route) | Should -Contain '#/agents/all/agent-catalog'
        ($plan.KnownRequests | Where-Object Name -eq 'AIBaselineSummary').PathTemplate |
            Should -BeExactly '/fd/purview/apiproxy/cpm/v1.0/Tenant/AIBaselineSummary'
    }

    It 'includes observed admin routes in the agent and Copilot plan without click actions' {
        $plan = New-PortalSurfaceDiscoveryPlan -RepositoryRoot $repoRoot -PlanIds 'agent-copilot-browser'
        $expected = [ordered]@{
            CopilotCode = '#/copilot/code'
            CopilotPrompts = '#/copilot/promptcatalog'
            CopilotCostManagement = '#/copilot/costmanagement/overview'
            AgentsMap = '#/agents/map'
            AgentsDeleted = '#/agents/deleted-agents'
            AgentsShadowAI = '#/agents/shadow'
            AgentsToolsRegistry = '#/agents/tools/all/plugins'
            AppsOverview = '#/apps/overview'
            AppsAll = '#/apps/all'
            AppsMonitor = '#/apps/monitor'
            AppsSettings = '#/apps/settings'
            AppsEnvironmentGroups = '#/apps/settings/environment-groups'
        }

        foreach ($name in $expected.Keys) {
            $entry = $plan.Routes | Where-Object Name -eq $name
            $entry.Route | Should -BeExactly $expected[$name]
            @($entry.Interactions).Count | Should -Be 0
        }

        @($plan.Routes.Route) | Should -Contain '#/copilot/managecost'
        @($plan.Routes.Route) | Should -Contain '#/agents/all/map'
        @($plan.Routes.Route) | Should -Contain '#/agents/tools'
    }

    It 'generates write probe plans with resolved placeholders' {
        $tenantId = '11111111-1111-1111-1111-111111111111'
        $plan = New-PortalSurfaceWriteProbePlan -RepositoryRoot $repoRoot -PlanIds @('settings-write-probes', 'agent-copilot-write-probes') -TenantId $tenantId
        $peoplePronouns = $plan.Requests | Where-Object Name -eq 'PeoplePronouns'
        $agentSharedSettings = $plan.Requests | Where-Object Name -eq 'AgentSharedSettings-Patch-SettingsWrapper'

        $peoplePronouns.Path | Should -Be "/fd/peopleadminservice/$tenantId/settings/pronouns"
        $peoplePronouns.Methods | Should -Contain 'Patch'
        $agentSharedSettings.BodySource | Should -Be 'AgentSharedSettingsSettings'
        $agentSharedSettings.BodyWrapperProperty | Should -Be 'settings'
    }

    It 'exports registry-backed mapping overrides for sync' {
        $mappings = Convert-PortalSurfaceRegistryToCmdletApiMappings -RepositoryRoot $repoRoot
        $enhancedRestoreMapping = $mappings | Where-Object Cmdlet -eq 'Get-M365AdminEnhancedRestoreStatus'

        $enhancedRestoreMapping.ApiUri | Should -Be 'https://admin.cloud.microsoft/fd/msgraph/beta/$batch'
        $enhancedRestoreMapping.Method | Should -Be 'POST'
        $enhancedRestoreMapping.MatchBodyIncludes | Should -Contain 'solutions/backupRestore/protectionUnits/microsoft.graph.mailboxProtectionUnit/$count'
    }

    Context 'Read mappings exported for documentation sync' {
        BeforeAll {
            $mappings = Convert-PortalSurfaceRegistryToCmdletApiMappings -RepositoryRoot $repoRoot
        }

        It 'binds the report entity from the MWS query string' {
            $uri = 'https://admin.cloud.microsoft/admin/api/reports/GetMWSUsers?entityname={EntityName}'
            $rows = @($mappings | Where-Object ApiUri -CEQ $uri)
            $rows | Should -HaveCount 1
            $rows[0].Cmdlet | Should -BeExactly 'Get-M365AdminReportSetting'
            $rows[0].Method | Should -BeExactly 'GET'
            $rows[0].Parameters.Name | Should -BeExactly 'fixed:MWSUsers'
            $rows[0].Parameters.EntityName | Should -BeExactly 'query:entityname'
        }

        It 'exports the bare <View> GET path with route and optional query bindings' -ForEach @(
            @{
                Cmdlet = 'Get-M365AdminBillingSetting'
                View = 'LicensedProductAllotments'
                Path = '/fd/m365licensing/v3/licensedProducts/{ProductId}/allotments'
                Bindings = @{
                    ProductId = 'route:ProductId'
                    AllotmentSourceOwnerType = 'query:allotmentSourceOwnerType'
                    AllotmentSourceState = 'query:allotmentSourceState'
                    AllotmentSourceType = 'query:allotmentSourceType'
                }
            }
            @{
                Cmdlet = 'Get-M365AdminSecuritySetting'
                View = 'CloudAppDiscoveryAggregatedAppsDetails'
                Path = "/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams/{StreamId}/microsoft.graph.security.aggregatedAppsDetails(period=duration'P90D')"
                Bindings = @{ StreamId = 'route:StreamId'; Filter = 'query:$filter' }
            }
        ) {
            $rows = @($mappings | Where-Object ApiUri -CEQ "https://admin.cloud.microsoft$Path")
            $rows | Should -HaveCount 1
            $rows[0].Cmdlet | Should -BeExactly $Cmdlet
            $rows[0].Method | Should -BeExactly 'GET'
            $parameters = $rows[0].Parameters
            $parameters.Name | Should -BeExactly "fixed:$View"
            $parameters.Count | Should -Be ($Bindings.Count + 1)
            foreach ($key in $Bindings.Keys) {
                ($parameters.Keys -ccontains $key) | Should -BeTrue
                $parameters[$key] | Should -BeExactly $Bindings[$key]
            }
        }

        It 'exports one exact GET mapping for <Cmdlet> <View>' -ForEach @(
            @{ Cmdlet = 'Get-M365AdminCompanySetting'; View = 'SharePointSiteCreationSources'; Path = '/_api/SPO.Tenant/GetSPOSiteCreationSources' }
            @{ Cmdlet = 'Get-M365AdminCompanySetting'; View = 'SharePointInternalTenantSettings'; Path = '/_api/SPOInternalUseOnly.Tenant?$select=DefaultSharingLinkType,DefaultLinkPermission,MajorVersionLimit,ExpireVersionsAfterDays' }
            @{ Cmdlet = 'Get-M365AdminTenantSetting'; View = 'UnifiedStorageQuotaEligibility'; Path = '/_api/v2.1/unifiedStorageQuotaEligible' }
            @{ Cmdlet = 'Get-M365AdminBillingSetting'; View = 'CloudLicensingAllotments'; Path = '/fd/MSGraph/beta/admin/cloudLicensing/allotments' }
            @{ Cmdlet = 'Get-M365AdminMicrosoftEdgeSetting'; View = 'ConfigurationCategories'; Path = '/fd/msgraph/beta/deviceManagement/configurationCategories' }
            @{ Cmdlet = 'Get-M365AdminSecuritySetting'; View = 'CloudAppDiscoveryUploadedStreams'; Path = '/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams' }
            @{ Cmdlet = 'Get-M365AdminBillingSetting'; View = 'BillingModel'; Path = '/admin/api/billing/BillingModel' }
            @{ Cmdlet = 'Get-M365AdminBillingSetting'; View = 'LicenseRequestSummary'; Path = '/admin/api/licenses/requests/summary' }
            @{ Cmdlet = 'Get-M365AdminBillingSetting'; View = 'PurchaseServiceFieldLedFlag'; Path = '/fd/commerceapi/my-org/purchaseService.isFieldLedDeschutes' }
            @{ Cmdlet = 'Get-M365AdminBillingSetting'; View = 'MarketplaceOfferRecommendation'; Path = '/admin/api/offerrec/marketplaceoffer' }
            @{ Cmdlet = 'Get-M365AdminMicrosoft365BackupSetting'; View = 'BackupRestoreSolution'; Path = '/fd/msgraph/beta/solutions/backupRestore' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'DeviceCount'; Path = '/fd/msgraph/v1.0/devices/$count' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'UserCount'; Path = '/fd/msgraph/v1.0/users/$count' }
            @{ Cmdlet = 'Get-M365AdminTenantSetting'; View = 'AdminDashboardTenantSettings'; Path = '/admin/api/admindashboard/tenantsettings' }
            @{ Cmdlet = 'Get-M365AdminTenantSetting'; View = 'HasObjectsWithDirSyncErrors'; Path = '/admin/api/DirsyncManagement/hasobjectswithdirsyncerrors' }
            @{ Cmdlet = 'Get-M365AdminTenantSetting'; View = 'DirectorySyncManagement'; Path = '/admin/api/DirsyncManagement/manage' }
            @{ Cmdlet = 'Get-M365AdminUserSetting'; View = 'RememberPreferences'; Path = '/admin/api/rememberpreferences' }
            @{ Cmdlet = 'Get-M365AdminUserSetting'; View = 'DarkMode'; Path = '/admin/api/navigation/darkmode' }
            @{ Cmdlet = 'Get-M365AdminUserSetting'; View = 'AdministrativeUnitCustomization'; Path = '/admin/api/rbac/adminunit/customization' }
            @{ Cmdlet = 'Get-M365AdminUserSetting'; View = 'DirectoryRoleCustomization'; Path = '/admin/api/rbac/roles/customization' }
            @{ Cmdlet = 'Get-M365AdminDomain'; View = 'Summary'; Path = '/admin/api/Domains/Summary' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'MessageCenterMessages'; Path = '/admin/api/messagecenter' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'MessageCenterDisplayPreferences'; Path = '/admin/api/messagecenter/GetDisplayPreferences' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'MessageCenterPlannerIntegrationPreferences'; Path = '/admin/api/messagecenter/GetPlannerIntegrationPreferences' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'MessageCenterPlannerIntegrationTaskSet'; Path = '/admin/api/messagecenter/GetPlannerIntegrationTaskSet' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'MessageCenterConfiguration'; Path = '/admin/api/messagecenter/configuration' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'ServiceHealthDisplayPreferences'; Path = '/admin/api/servicehealth/getDisplayPreferences' }
            @{ Cmdlet = 'Get-M365AdminHealth'; View = 'ServiceHealthActiveCM'; Path = '/admin/api/servicehealth/status/activeCM' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'AdminDashboardPreferences'; Path = '/admin/api/admindashboard/preferences' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'OverviewMetrics'; Path = '/admin/api/metrics/GetOverviewMetrics' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'InactiveUsersOneDriveUsage'; Path = '/admin/api/products/inactiveUsers/OneDriveUsage' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'InactiveUsersOneDriveUsageVSB'; Path = '/admin/api/products/inactiveUsers/OneDriveUsageVSB' }
            @{ Cmdlet = 'Get-M365AdminReportSetting'; View = 'InactiveUsersTeamsUsage'; Path = '/admin/api/products/inactiveUsers/TeamsUsage' }
            @{ Cmdlet = 'Get-M365AdminAppSetting'; View = 'Briefing'; Path = '/admin/api/settings/apps/briefing' }
            @{ Cmdlet = 'Get-M365AdminAppSetting'; View = 'Microsoft365Groups'; Path = '/admin/api/settings/apps/m365groups' }
        ) {
            $uri = "https://admin.cloud.microsoft$Path"
            $matchesForUri = @($mappings | Where-Object { $_.Cmdlet -eq $Cmdlet -and $_.ApiUri -eq $uri })
            $matchesForUri.Count | Should -Be 1
            $mapping = $matchesForUri[0]
            $mapping.Cmdlet | Should -BeExactly $Cmdlet
            $mapping.ApiUri | Should -BeExactly $uri
            $mapping.Method | Should -BeExactly 'GET'
            $mapping.Parameters.Count | Should -Be 1
            if ($Cmdlet -eq 'Get-M365AdminDomain') {
                $mapping.Parameters.Keys | Should -BeExactly 'Summary'
                $mapping.Parameters.Summary | Should -BeExactly 'fixed:true'
                $mapping.SwitchParameters | Should -BeExactly @('Summary')
            }
            else {
                $mapping.Parameters.Keys | Should -BeExactly 'Name'
                $mapping.Parameters.Name | Should -BeExactly "fixed:$View"
                $mapping.Contains('SwitchParameters') | Should -BeFalse
            }
        }
    }

    It 'returns tracked request prefixes from the registry' {
        $trackedPrefixes = Get-PortalSurfaceTrackedRequestPrefixes -RepositoryRoot $repoRoot

        $trackedPrefixes | Should -Contain '/admin/api/'
        $trackedPrefixes | Should -Contain '/adminportal/home/'
        $trackedPrefixes | Should -Contain '/fd/'
        $trackedPrefixes | Should -Contain '/_api/'
    }
}
