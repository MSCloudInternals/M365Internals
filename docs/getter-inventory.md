# Public getter inventory

The 60 files in `M365Internals/functions/Get-*.ps1` fall into the families below. Names omit `Get-M365Admin` unless written in full. Counts come from parsing each file with PowerShell's `Parser.ParseFile` and counting nested `CommandAst` nodes by `GetCommandName()`. This excludes help examples and includes local functions. A site can run zero or many times depending on the view, loops and cache state.

## Request families

**46 getters contain 175 direct Get-M365AdminPortalData sites.** The table partitions those getters by site count. For example, SearchSetting funnels eight local Get-SearchPortalData calls through one site. CopilotOverview has 33 sites across branches.

| Sites per file | Getters |
| ---: | --- |
| 1 | AgentFrontierAccess, AppSetting, BillingSetting, BookingsSetting, BrandCenterSetting, ContentUnderstandingSetting, CopilotCreditCost, CopilotPrompt, CopilotPromptReport, Feature, Group, Health, Navigation, NeptuneConfigurationPlan, NeptuneCreditRequest, PartnerClient, PeopleSetting, Recommendation, SearchSetting, SelfServicePurchaseSetting, Service, TenantRelationship, TenantSetting, UserOwnedAppSetting, VivaSetting |
| 2 | CopilotPinPolicy, Domain, PayAsYouGoService, SecuritySetting |
| 3 | CompanySetting, EdgeSiteList, ReportSetting |
| 4 | Microsoft365GroupSetting |
| 5 | CopilotBillingUsage, CopilotConnector, Microsoft365BackupSetting, UserSetting |
| 6 | IntegratedAppSetting |
| 7 | AgentTool |
| 8 | AgentSetting |
| 9 | Microsoft365InstallationOption, MicrosoftEdgeSetting |
| 12 | Agent, AgentOverview |
| 13 | CopilotSetting |
| 33 | CopilotOverview |

Keep the existing helper for these reads. It defaults to GET and 15 minutes, clears the selected key on Force, skips null writes and normally enumerates arrays. Domain's Verified view opts into PreserveJsonArray. Seven direct sites specify POST (AgentTool, CopilotCreditCost, CopilotPromptReport and four in UserSetting). SearchSetting also passes POST through its local wrapper for FirstRunExperience and Qnas. Keys must distinguish request inputs, including the Qnas body hash.

Three mixed transport cases also appear above. AgentSetting uses Invoke-M365AdminRestMethod for UserRoles and MicrosoftEdgeSetting uses it for a device count. Group uses the helper for Labels and Permissions and a separate Groups POST described below.

**The other 14 getters** have no direct Get-M365AdminPortalData call.

| Count | Getters | Contract and decision |
| ---: | --- | --- |
| 2 | HomeData, ShellInfo | Share the Homepage GET and platform metadata wrapper described below. |
| 1 | DirectorySyncError | Keep the admin REST POST, 15-minute list cache and directory synchronization wrapper. |
| 1 | EnhancedRestoreStatus | Keep Graph batch POST and separate summary and raw entries. Both expire after 15 minutes and Force clears both. |
| 1 | IntuneDevice | Cache validated JSON text for the default 15 minutes. Force skips the lookup. Reparse with NoEnumerate and string dates, require an array and project one summary per device. |
| 1 | Notification | Keep one uncached single-attempt GET. Parse content with string dates and return the envelope including polling metadata. |
| 4 | AppEnvironmentGroup, ManagedApp, Get-M365PowerPlatformEnvironment, Get-M365PowerPlatformRuleBasedPolicy | Direct Invoke-RestMethod without module cache. Three GETs and one ManagedApp JSON POST. Keep endpoint construction and validation local. Default output adds a type to a copy, raw views use the provider result. |
| 2 | PartnerRelationship, SearchAndIntelligenceSetting | Delegate to PartnerClient or to SearchSetting, ReportSetting and Service respectively. Preserve the underlying caches and view composition. |
| 2 | CommandCatalog, Get-M365PortalConnectionStatus | Local inspection. No getter request to consolidate. |

Response shaping crosses request families. ConvertTo-M365AdminResult retains RawData and adds metadata, while Add-M365TypeName can label a provider envelope or a projected summary. Six getters also use New-M365AdminResultBundle (AppSetting, BrandCenterSetting, CompanySetting, IntegratedAppSetting, Microsoft365BackupSetting, UserSetting). Preserve per-view unavailable results and projections. Resolve-M365AdminOutput gives RawJson precedence, serializes the supplied raw value at depth 30 by default and enumerates plain Raw arrays.

### Microsoft 365 Backup and enhanced restore

Microsoft365BackupSetting defaults to `All`. The `M365Admin.Microsoft365BackupSetting` bundle lists five typed sections in `AvailableItems` and keeps their unwrapped data in `RawData`. Request `BackupRestoreSolution` separately. Individual sections use `M365Admin.Microsoft365BackupSetting.<Name>` wrappers with `RawData`, except for the restore summary.

Each forced `All` invocation makes one restore batch request. The bundle derives `EnhancedRestoreStatus` from the complete batch in `RawData.EnhancedRestoreStatus`. Both the standalone getter and the named section return an `M365Admin.EnhancedRestoreStatus` summary by default. Its `RawResponses` array contains the non-null subresponses and is empty when none are present. For restore status, `-Raw` returns the complete batch and `-RawJson` serializes it.

Missing or non-200 subresponses and null bodies leave counts null. For HTTP 200, integer text and Int64 values within Int32 range become Int32. Other bodies, including unrecognized text, objects, booleans and fractions, retain their original values.

With `-Force`, both `All` and `AzureSubscriptionPermissions` make one subscription-list request and one permissions request per entry with a nonblank ID. Before and after consolidation, 0, 1 and 3 valid entries produced 0, 1 and 3 permissions requests respectively. That comparison used integer restore counts. The [backup tests](../tests/functions/Get-M365AdminMicrosoft365BackupSetting.Tests.ps1) also cover skipped null entries and the single restore batch. A null subscription list yields empty permission `Items` and `RawData` arrays. For the permissions section alone, `-Raw` emits records individually and `-RawJson` preserves the array, including `[]`.

## Paging decisions

Six getters expose eight ways to request a subsequent page. Each leaves progression to the caller. Keep these separate because cursor placement, validation and cache representation differ.

| View | Next request | Cache and response |
| --- | --- | --- |
| AgentTool Registry | Pass nextLink as ContinuationToken, escaped into the GET query with pageSize 500 | Portal helper caches the envelope by view and page |
| AgentTool PendingRequests | Pass nextPageToken as ContinuationToken in the POST body with pageSize 500 | Separate view key, null initial token |
| Health MessageCenterMessages and ServiceHealthActiveCM | Set Top and Skip per view. Optional Filter values are URI-encoded once. | Cache each query separately and preserve the response envelope. |
| Group Groups | Pass PageToken in the sorted POST body, initially null | Parse raw Content at depth 20, cache parsed data for 15 minutes and wrap the default result |
| ManagedApp | POST SkipToken alongside Top (default 100) in query options | Uncached provider response |
| AppEnvironmentGroup | Supply the returned @odata.nextLink as NextLink after collection URL validation | Uncached provider response |
| Get-M365PowerPlatformEnvironment | Select Top and Skip in the GET query | Uncached envelope retains opaque next-link metadata |

Group and AgentTool append `:Page:` plus the SHA-256 hex digest of the UTF-8 cursor to the base key for subsequent pages. Only the key suffix is identical. A shared pager would couple three different wire formats. Agent RegistryInventory returns nextLink as metadata only. NeptuneCreditRequest's Top limits results and its key includes the encoded path. Fixed limits such as AgentOverview's four pagesize=100 reports do not imply automatic traversal.

## Consolidation and measured behavior

HomeData and ShellInfo had the same cache lookup, expiry check, Force clear, Homepage headers (including `x-adminapp-request` set to `/homepage`), request, cache write, conversion and error handling. Get-M365AdminPlatformMetadataResult now owns that sequence. The two public functions retain their parameters and begin blocks. Across the pair including the helper, request sites fell from 2 to 1, cache write sites from 2 to 1 and conversion sites from 4 to 2. Keeping separate hit and miss conversions preserves the original catch boundary. The broader portal helper would change error wrapping, null handling and request construction.

| Getter | Cache key | TTL in minutes | Endpoint |
| --- | --- | ---: | --- |
| HomeData | M365AdminHomeData | 5 | /adminportal/home/ClassicModernAdminDataStream?ref=/homepage |
| ShellInfo | ShellInfo | 15 | /admin/api/coordinatedbootstrap/shellinfo |

On cache hits and fresh reads, HomeData and ShellInfo return one `M365Admin.HomeData` or `M365Admin.ShellInfo` wrapper by default. Each includes `ItemName`, `Category`, `Endpoint` and the original payload in `RawData`. For array payloads, the wrapper also exposes `Items`. The `-Raw` view emits each element separately and `-RawJson` serializes the entire array.

Pester 6.2.0 ran the same eight cases before and after extraction. All eight passed in each run. The fixture emits one intact array at the mocked Invoke-M365PortalRequest boundary and simulates cache entries. Each row below applies independently to both getters. Request counts are incremental for cold default, cached Raw, cached RawJson and forced RawJson in order.

| Input rows | Default wrappers before → after | Raw rows before → after | JSON array length before → after | Requests before | Requests after |
| ---: | --- | --- | --- | --- | --- |
| 0 | 1 → 1 | 0 → 0 | 0 → 0 | 1, 0, 0, 1 | 1, 0, 0, 1 |
| 1 | 1 → 1 | 1 → 1 | 1 → 1 | 1, 0, 0, 1 | 1, 0, 0, 1 |
| 3 | 1 → 1 | 3 → 3 | 3 → 3 | 1, 0, 0, 1 | 1, 0, 0, 1 |

Across six successful sequences, 24 getter calls made 12 mocked requests in each run. Two additional expired-cache cases check endpoint-specific failures and zero writes. The benefit is one implementation to maintain. These measurements cover getter behavior with synthetic payloads and exclude transport parsing, retries and live service behavior.

Run offline from the repository root in a fresh PowerShell process.

```powershell
Import-Module Pester -RequiredVersion 6.2.0
Import-Module ./M365Internals/M365Internals.psd1
Invoke-Pester ./tests/functions/Get-M365AdminPlatformMetadata.Tests.ps1 -Output Detailed
```
