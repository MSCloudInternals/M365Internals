# Public getter inventory

The module has 61 getters among 83 public commands. Names omit `Get-M365Admin` unless written in full. The counts below cover `M365Internals/functions/Get-*.ps1` with the CopilotSetting and SearchAndIntelligenceSetting aggregation changes.

For each file, PowerShell's `Parser.ParseFile` and `FindAll(..., $true)` count nested `CommandAst` nodes by `GetCommandName()`. This includes local functions and excludes help examples and private helper files. A **site** is one occurrence in source. A loop can invoke it many times and a cache hit can avoid a network request entirely.

## Request families

**47 getters contain 174 direct `Get-M365AdminPortalData` sites.** At PR #133 the count was 172 across 44 getters. Sharing the CopilotSetting compliance read reduced its count from 13 to 12. HomeData, ShellInfo and SupportSetting each added one direct site. SearchAndIntelligenceSetting still delegates every read. SearchSetting funnels eight local `Get-SearchPortalData` calls through one site.

| Sites per file | Getters |
| ---: | --- |
| 1 | AgentFrontierAccess, AppSetting, BillingSetting, BookingsSetting, BrandCenterSetting, ContentUnderstandingSetting, CopilotCreditCost, CopilotPrompt, CopilotPromptReport, Feature, Group, Health, HomeData, Navigation, NeptuneConfigurationPlan, NeptuneCreditRequest, PartnerClient, Recommendation, SearchSetting, SelfServicePurchaseSetting, Service, ShellInfo, SupportSetting, TenantRelationship, TenantSetting, UserOwnedAppSetting |
| 2 | CompanySetting, CopilotPinPolicy, Domain, PayAsYouGoService, SecuritySetting |
| 3 | EdgeSiteList, ReportSetting |
| 4 | Microsoft365GroupSetting |
| 5 | CopilotBillingUsage, CopilotConnector, Microsoft365BackupSetting, UserSetting |
| 6 | IntegratedAppSetting |
| 7 | AgentTool |
| 8 | AgentSetting |
| 9 | Microsoft365InstallationOption, MicrosoftEdgeSetting |
| 12 | Agent, AgentOverview, CopilotSetting |
| 33 | CopilotOverview |

The [portal helper](../M365Internals/internal/functions/M365PortalTransport.ps1) defaults to GET. Seven direct sites specify POST (AgentTool, CopilotCreditCost, CopilotPromptReport and four in UserSetting). SearchSetting also passes POST through its local wrapper for FirstRunExperience and Qnas.

Three getters mix transports. AgentSetting uses `Invoke-M365AdminRestMethod` for the UserRoles POST and MicrosoftEdgeSetting uses it for a device count GET. Both bypass the portal data cache. Group uses the helper for Labels and Permissions and a separate Groups POST described below.

**The other 14 getters** have no direct `Get-M365AdminPortalData` call.

| Count | Getters | Contract and decision |
| ---: | --- | --- |
| 1 | DirectorySyncError | Read-only POST with an empty JSON object and the module data cache policy. Force refreshes the whole provider response. Filter, Skip and First select local rows only, defaulting to 100 rows with a maximum of 1,000. Raw streams selected rows and RawJson preserves the array. |
| 1 | EnhancedRestoreStatus | Graph batch POST with separate summary and raw entries under the module data policy. Force clears both. A subresponse status of 400 or higher suppresses both writes. |
| 1 | IntuneDevice | Cache validated JSON text under the data policy. Force skips the lookup without evicting the old entry first. Reparse with NoEnumerate and string dates, require an array and project one summary per device. |
| 1 | Notification | One uncached, single-attempt GET. The default `M365Admin.Notification` envelope retains date text, polling metadata and extra fields. Raw returns the untyped envelope. RawJson serializes it once. No polling follows. |
| 4 | AppEnvironmentGroup, ManagedApp, Get-M365PowerPlatformEnvironment, Get-M365PowerPlatformRuleBasedPolicy | Each calls `Invoke-M365PowerPlatformRead` once. The getters build and validate their own endpoints. |
| 2 | PeopleSetting, VivaSetting | Use `Get-M365AdminSettingSection`. VivaSetting All shares the private account SKU read with TenantSetting. |
| 2 | PartnerRelationship, SearchAndIntelligenceSetting | Delegate to PartnerClient or to SearchSetting, ReportSetting and Service respectively. Preserve the underlying caches and view composition. |
| 2 | CommandCatalog, Get-M365PortalConnectionStatus | Local inspection. No getter request to consolidate. |

### Delegated reads

PR #132 moved the four Power Platform requests to one private `Invoke-RestMethod` site in [M365PortalTransport.ps1](../M365Internals/internal/functions/M365PortalTransport.ps1). The helper uses bearer authentication, disables redirects and sends no portal context headers. It uses GET unless the caller supplies a query. Only ManagedApp supplies one, posted as compressed JSON. These reads have no module cache or `-Force`. The helper passes a top-level array intact to the getter. Default output adds a type name to a copy, `-Raw` enumerates the provider array and `-RawJson` serializes it whole, including `[]`.

PR #133 replaced three direct portal sites with one private site in [Get-M365AdminSettingSection](../M365Internals/internal/functions/M365AdminSettings.ps1). Its eight public call sites use a getter-specific prefix and section name for the key, forward `-Force` and pass headers only when bound. A missing body, empty pipeline or JSON null produces a tenant-specific unavailable result. False, zero, empty strings and JSON arrays (including `[]`) remain values. Exceptions propagate.

- CompanySetting has one section call site for canonical names. DataLocation retains two direct reads with DataLocation headers. KeyboardShortcuts is informational.
- PeopleSetting has three section sites. The default PersonInfoOnProfileCards combines ProfileCardProperties and ConnectorProperties. A third site handles individual selections.
- VivaSetting has four section sites. In `All`, Modules, Roles and GlintClient use Viva headers. The private `Get-M365AdminTenantAccountSkus` read uses the TenantSetting key. The named Viva AccountSkus view keeps its separate VivaSetting key. Neither SKU read sends Viva headers.

The [section tests](../tests/functions/M365SettingSectionOutput.Tests.ps1) exercise mocked web responses through parsing and the real cache. People and Viva stream individual array rows by default and with `-Raw`. Company keeps its typed default wrappers with array `Items` and `RawData`, and streams individual raw rows. Grouped properties and `-RawJson` retain complete arrays on cold, forced and cached reads, including both Company DataLocation responses. TenantSetting AccountSkus streams rows, while Viva All retains the SKU collection. Both label copies of structured SKU objects by default and leave raw rows untyped.

## Cache and request headers

54 getters expose `-Force`. The [in-memory cache](../M365Internals/internal/functions/M365AdminCache.ps1) prefixes keys with the tenant ID when available, removes expired entries on lookup and copies values on storage and retrieval. The module caches data for 15 minutes by default. `Set-M365DataCachePolicy` overrides that duration for all tenants or disables data caching at zero. Broker entries retain their own deadlines. Cache writes also prune expired entries at most once per minute. Force skips copying the old value and clears the selected key before requesting fresh data. Output switches normally reuse that key. Preserve the inputs that distinguish requests, including the Qnas body hash, DashboardLayout category and culture, and the case-sensitive MWSUsers entity name encoded as UTF-8 hex.

[Invoke-M365PortalRequest](../M365Internals/internal/functions/Invoke-M365PortalRequest.ps1) copies the base headers and overlays request headers. A profile's HTTP `Cache-Control: no-cache` does not disable the module cache. Keep the context with the view, even when two views use the same transport.

| View | Header behavior |
| --- | --- |
| HomeData, ShellInfo, dashboard preferences, dashboard tenant settings and DarkMode | Homepage profile with `x-adminapp-request` set to `/homepage` |
| SearchSetting and Recommendation M365Suggestions | MicrosoftSearch profile (`/MicrosoftSearch`). Other Recommendation views use Homepage. |
| CompanySetting, TenantSetting and PayAsYouGoService data location reads | DataLocation profile |
| VivaSetting Modules, Roles and GlintClient | Viva profile (`/viva`) |
| AppSetting Microsoft365OnTheWeb and OfficeOnline, BrandCenterSetting, Microsoft365BackupSetting | OfficeOnline, BrandCenter and EnhancedRestore profiles respectively |
| ReportSetting UserCount and DeviceCount, MicrosoftEdgeSetting device count | `ConsistencyLevel` set to `eventual` |
| CopilotOverview and CopilotSetting AI baseline | Purview tenant and client headers with a fresh request ID |

## Pipeline and aggregate output

Only the local CommandCatalog getter accepts pipeline input. It matches literal command names by value or by the `Name` or `CmdletName` property. Use explicit `-CmdletName` for wildcards.

60 getters expose both `-Raw` and `-RawJson`. Only `Get-M365PortalConnectionStatus` omits them. Its local `M365Portal.ConnectionStatus` result contains only `ConnectionPresent` and `RetainedBrowserProfile`. [Resolve-M365AdminOutput](../M365Internals/internal/functions/M365AdminOutput.ps1) uses the default value when no raw value is supplied. `-RawJson` takes precedence, leaves null as null and serializes a non-null value once at depth 30 by default. Plain `-Raw` normally enumerates arrays.

`ConvertTo-M365AdminResult` retains `RawData` and adds metadata. `Add-M365TypeName` can label an envelope or a summary. Six getters use `New-M365AdminResultBundle` (AppSetting, BrandCenterSetting, CompanySetting, IntegratedAppSetting, Microsoft365BackupSetting and UserSetting).

| Input or view | What the pipeline receives |
| --- | --- |
| PartnerClient DAP and Domain Verified lists | One default wrapper with Items and RawData, individual raw rows or one JSON array. A PartnerClient GDAP envelope with a nested Clients array stays one object. |
| Agent ShadowAgents, Recommendation, EdgeSiteList SiteLists and Notifications | Individual rows in default and raw output, one array in JSON. EdgeSiteList All keeps both responses in one object. |
| CommandCatalog | Individual entries by default, groups with Raw and one group array per input with RawJson (including `[]` for a miss). |
| Health | A top-level array stays one object in default and raw output. Only the default copy gets a type name. |
| TenantSetting AdminDashboardTenantSettings, DirectorySyncManagement, HasObjectsWithDirSyncErrors and UnifiedStorageQuotaEligibility | One default wrapper. A raw array stays one pipeline object. |

`PreserveJsonArray` keeps empty and single-item arrays intact through parsing and cache hits. The views above use it except for CommandCatalog, which builds its output locally. UserSetting RememberPreferences and ReportSetting's InactiveUsers views, MWSUsers, UserCount and DeviceCount also opt in. These two getters still enumerate arrays with `-Raw`. The [pipeline tests](../tests/functions/Get-M365AdminPipeline.Tests.ps1) cover the distinction between preserving an array for JSON and streaming its rows.

### Failure summaries

The diagnostic helper recognizes explicit HTTP and status-code markers and the exact messages `Unauthorized` and `Forbidden`. Safe summaries use the numeric status and its standard name, or `Unknown` for an unnamed code. Only 4xx and 5xx statuses populate an unavailable result's `HttpStatusCode`. Missing or unclassified statuses retain the caller's fallback guidance. Provider text stays out of the summary.

AppSetting uses the same recognition for the opt-in Briefing and Microsoft365Groups 404 fallback. Dynamics365ConnectionGraph, Dynamics365SalesInsights, OfficeScripts and UserOwnedAppsAndServices retain their narrower historical 400/404 message patterns. Other failures propagate.

### Grouped and flat reads

Each count is the number of calls to `Get-M365AdminPortalData` in one successful mocked `All` invocation. Both shapes forward `-Force` and share results within that invocation even when forced. Cache hits can reduce transport calls.

| Getter | Default All | All with Raw or RawJson |
| --- | --- | --- |
| [CopilotSetting](../M365Internals/functions/Get-M365AdminCopilotSetting.ps1) | 10 calls. Optimize contains all ten settings. ViewAll holds independent copies of the first five. | 10 calls. One flat object with the Optimize fields. PanelPreferences and CodeAutoApprove require explicit selection. |
| [SearchAndIntelligenceSetting](../M365Internals/functions/Get-M365AdminSearchAndIntelligenceSetting.ps1) | 15 calls across six sections. Insights gets an independent copy of Overview's UsageAnalytics. | 15 calls for 12 distinct fields. News needs three calls and AdoptionScore needs two. The flat object retains the underlying getters' default results. |

Selecting ViewAll alone makes five calls. In grouped All, CopilotSetting copies even an unavailable SecurityCopilotAuth result to both pages after one attempt. Optimize and flat All isolate audit and compliance failures. An individual AuditEnabled error propagates.

In grouped All, SearchAndIntelligenceSetting retries UsageAnalytics in Insights if the first read throws, returns null or yields an unavailable result. The retry adds one call for a total of 16 when all other reads succeed. Grouped All converts a thrown section error to an unavailable result and continues. Named Configurations also catches errors. Other named sections and flat All propagate thrown errors.

TenantRelationship defaults to MultiTenantOrganization. Selecting MultiTenantCollaboration makes four calls through a single site, using the same cache keys as the individual views. A failed read produces an unavailable result for that section. `-Raw` retains the grouping.

CopilotOverview and CopilotBillingUsage separately reuse selected non-null results within one invocation, even with `-Force`. A null result remains eligible for another read in a later section.

### Microsoft 365 Backup and enhanced restore

Microsoft365BackupSetting defaults to `All`. The `M365Admin.Microsoft365BackupSetting` bundle lists five typed sections in `AvailableItems` and keeps their unwrapped data in `RawData`. Request `BackupRestoreSolution` separately. Individual sections use `M365Admin.Microsoft365BackupSetting.<Name>` wrappers with `RawData`, except for the restore summary.

Each forced `All` invocation makes one restore batch request. The bundle derives `EnhancedRestoreStatus` from the complete batch in `RawData.EnhancedRestoreStatus`. Both the standalone getter and the named section return an `M365Admin.EnhancedRestoreStatus` summary by default. Its `RawResponses` array contains the non-null subresponses and is empty when none are present. For restore status, `-Raw` returns the complete batch and `-RawJson` serializes it.

Missing or non-200 subresponses and null bodies leave counts null. For HTTP 200, integer text and Int64 values within Int32 range become Int32. Other bodies, including unrecognized text, objects, booleans and fractions, retain their original values.

With `-Force`, both `All` and `AzureSubscriptionPermissions` make one subscription-list request and one permissions request per entry with a nonblank ID. A null subscription list yields empty permission `Items` and `RawData` arrays. For the permissions section alone, `-Raw` emits records individually and `-RawJson` preserves the array, including `[]`.

The original before-and-after comparison used integer restore counts. In both runs, 0, 1 and 3 valid entries produced 0, 1 and 3 permissions requests respectively. The [backup tests](../tests/functions/Get-M365AdminMicrosoft365BackupSetting.Tests.ps1) also cover skipped null entries and the single restore batch.

## Paging decisions

Seven getters expose nine ways to request a subsequent page. Each leaves progression to the caller. Keep these separate because cursor placement, validation and cache representation differ.

| View | Next request | Cache and response |
| --- | --- | --- |
| BillingSetting CloudLicensingAllotments | Supply the Graph @odata.nextLink as NextLink. Only the exact collection and a single skip token are accepted. | Forward the original escaped query through the fixed portal path and hash the page path for caching. |
| AgentTool Registry | Pass nextLink as ContinuationToken, escaped into the GET query with pageSize 500 | Cache by view and page. The request uses `x-adminapp-request` set to `/agents/tools/all/plugins`. |
| AgentTool PendingRequests | Pass nextPageToken as ContinuationToken in the POST body with pageSize 500, initially null | Separate view key. The request uses `/agents/tools/requests`. |
| Health MessageCenterMessages and ServiceHealthActiveCM | Set Top and Skip per view. Optional Filter values are URI-encoded once. | Append the SHA-256 hex digest of the full UTF-8 query path to the view key to distinguish filter case and offsets. |
| Group Groups | Pass PageToken in the sorted POST body, initially null. The request uses `/orgsettings/payasyougo` as its page header. | Parse raw Content with arrays and opaque PageToken text intact, cache non-null data under the module policy and wrap the default result. This view uses depth 100 for `-RawJson` |
| ManagedApp | POST SkipToken alongside Top (default 100) in query options | Uncached provider response |
| AppEnvironmentGroup | Supply @odata.nextLink as NextLink. The getter requires HTTPS on api.powerplatform.com port 443, the environmentGroups collection path and no user info or fragment. | Uncached provider response |
| Get-M365PowerPlatformEnvironment | Select Top and Skip in the GET query | Uncached envelope retains opaque next-link metadata |

Group and AgentTool append `:Page:` plus the SHA-256 hex digest of the UTF-8 cursor to the base key for subsequent pages. The first page uses the unsuffixed key. For these getters and Health, `-Force` refreshes only the requested page or query for the current tenant. Other views and pages remain cached.

Agent RegistryInventory returns continuation links as metadata only. NeptuneCreditRequest Top and ReportSetting OverviewMetrics Limit bound a request and contribute to its cache key. Neither advances a cursor. AgentOverview's four `pagesize=100` reports also stop after one page each.

### First-page reads by ID

Two [ID-based GETs](nodoc-coverage.md#id-based-reads) reuse existing portal call sites. Both return the first response envelope with its `value` array and any `@odata.nextLink`. Neither follows the link or accepts a cursor. These contracts were checked offline only.

| View | Required ID and optional filters | Default output |
| --- | --- | --- |
| [BillingSetting](../M365Internals/functions/Get-M365AdminBillingSetting.ps1) `LicensedProductAllotments` | Supply `-ProductId` for a licensed product. Optionally set `-AllotmentSourceOwnerType`, `-AllotmentSourceState` and `-AllotmentSourceType` independently. | A typed wrapper with the envelope in `RawData`. |
| [SecuritySetting](../M365Internals/functions/Get-M365AdminSecuritySetting.ps1) `CloudAppDiscoveryAggregatedAppsDetails` | Supply `-StreamId` for an uploaded stream. The period is fixed at `P90D`. Optional `-Filter` takes the OData expression without `$filter=`. | A copy of the envelope with a type name. |

Pass IDs and filter values unencoded. Each getter encodes them once and appends the SHA-256 hex digest of the full UTF-8 request path, including the query, to its view cache key. This keeps case-sensitive IDs and filters distinct. `-Force` refreshes only that combination. Use `-Raw` for the original envelope or `-RawJson` for its JSON representation.

## Platform metadata and historical measurements

`Get-M365AdminHomeData` and `Get-M365AdminShellInfo` call `Get-M365AdminPortalData -PreserveJsonArray` directly with Homepage headers, including `x-adminapp-request: /homepage`. The shared transport handles requests and caching, preserves the top-level array, and uses the original endpoint-specific failure messages. The dedicated `Get-M365AdminPlatformMetadataResult` helper was removed.

| Getter | Cache key | Default TTL in minutes | Endpoint |
| --- | --- | ---: | --- |
| HomeData | M365AdminHomeData | 15 | /adminportal/home/ClassicModernAdminDataStream?ref=/homepage |
| ShellInfo | ShellInfo | 15 | /admin/api/coordinatedbootstrap/shellinfo |

On cache hits and fresh reads, HomeData and ShellInfo return one `M365Admin.HomeData` or `M365Admin.ShellInfo` wrapper by default. Each includes `ItemName`, `Category`, `Endpoint` and the original payload in `RawData`. For array payloads, the wrapper also exposes `Items`. The `-Raw` view emits each element separately and `-RawJson` serializes the entire array.

The original Pester 6.2.0 comparison ran the same eight cases before and after the dedicated helper was extracted. All eight passed in each run. The fixture emitted one intact array at the mocked `Invoke-M365PortalRequest` boundary and simulated cache entries. Each row below applies independently to both getters. Request counts are incremental for cold default, cached Raw, cached RawJson and forced RawJson in order.

| Input rows | Default wrappers before → after | Raw rows before → after | JSON array length before → after | Requests before | Requests after |
| ---: | --- | --- | --- | --- | --- |
| 0 | 1 → 1 | 0 → 0 | 0 → 0 | 1, 0, 0, 1 | 1, 0, 0, 1 |
| 1 | 1 → 1 | 1 → 1 | 1 → 1 | 1, 0, 0, 1 | 1, 0, 0, 1 |
| 3 | 1 → 1 | 3 → 3 | 3 → 3 | 1, 0, 0, 1 | 1, 0, 0, 1 |

Across six successful sequences, 24 getter calls made 12 mocked requests in each run. Two additional expired-cache cases checked endpoint-specific failures and zero writes. These historical measurements covered getter behavior with synthetic payloads and excluded transport parsing, retries and live service behavior.

The current suite mocks `Invoke-WebRequest` with JSON responses to verify array preservation through parsing, caching, and output formatting. Run it offline from the repository root in a fresh PowerShell process.

```powershell
Import-Module Pester -RequiredVersion 6.2.0
Import-Module ./M365Internals/M365Internals.psd1
Invoke-Pester ./tests/functions/Get-M365AdminPlatformMetadata.Tests.ps1 -Output Detailed
```
