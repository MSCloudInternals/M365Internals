# Reviewing nodoc coverage

The 2026-12-31 comparison found **227 implemented operations and 96 missing**. The 2026-12-26 baseline used [nodoc fe8abf6](https://github.com/nathanmcnulty/nodoc/tree/fe8abf6/specifications/nodoc-m365-admin/specification) and M365Internals `20a0e4d` (80 exported functions, 218 implemented and 105 missing). The two [ID-based GETs](#id-based-reads) and seven Support reads account for the increase. Repeating the comparison with nodoc 4368009 gave the same totals.

**No new write is ready.** This update adds reads only. Common dashboard preferences have the strongest evidence for further review. Two shortlisted reads still need evidence of usable responses.

## Static coverage

The M365 Admin files contain 330 operations across 275 GETs, 53 POSTs and two PUTs. There are no PATCH or DELETE operations in this bundle. The comparison used 283 registry operations and flagged 194 of the 330 specification operations with pending schemas. The operation kinds reflect inferred intent. In particular, `ReadPost` alone cannot establish that replay is safe.

| Operation kind | Implemented | Alias | MethodDrift | RouteReferenceOnly | MissingFromRegistryAndCode | Total |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Read | 195 | 2 | 0 | 0 | 77 | 274 |
| ReadPost | 8 | 0 | 0 | 0 | 12 | 20 |
| Mutation | 24 | 2 | 2 | 0 | 5 | 33 |
| Unknown | 0 | 0 | 0 | 1 | 2 | 3 |
| **Total** | **227** | **4** | **2** | **1** | **96** | **330** |

Each row in the detailed report represents one specification operation. Multiple matching commands count once. Sharing results between getter sections changes the [number of calls per invocation](getter-inventory.md#grouped-and-flat-reads) without changing route coverage. The 24 direct mutation matches comprise 23 POSTs and one PUT (company theme). See the [existing setter lifecycles](settings-lifecycle.md) for the actual command scope. No row has status `ProposedWriteOnly`.

## Reproduce the comparison

Use the module tree containing Get-M365AdminSupportSetting and both [ID-based reads](#id-based-reads) with the nodoc revision above. For the historical baseline, use M365Internals `20a0e4d`. From the module repository, point the [comparison script](../build/Compare-M365AdminSpecCoverage.ps1) at the extracted split YAML files. This example writes the summary, details and high-confidence JSON reports to a temporary directory.

```powershell
$spec = '../nodoc/specifications/nodoc-m365-admin/specification'
$out = [System.IO.Directory]::CreateTempSubdirectory().FullName
$report = ./build/Compare-M365AdminSpecCoverage.ps1 -PassThru -SpecRoot $spec -OutputDirectory $out
$report.Summary.CoverageCounts
$report.Details | Group-Object Method | Select-Object Count, Name
$report.Details | Group-Object OperationKind, CoverageStatus | Select-Object Count, Name
$report.Details | Where-Object { $_.CoverageStatus -ne 'Implemented' -and ($_.OperationKind -in 'Mutation', 'Unknown' -or $_.AliasSource) } |
    Select-Object OperationId, Method, CoverageStatus, MatchedPathTemplate, MappedCmdlets
$report.HighConfidenceMissing | Select-Object File, OperationId, PathTemplate
```

The tool matches recognizable request patterns by method and path, ignoring query values and placeholder spelling. Check `MappingSources` and `RegistrySources` separately. Dynamic paths, bodies, external schema references and service behavior require manual review. The [synthetic comparison tests](../tests/general/CompareM365AdminSpecCoverage.Tests.ps1) cover classification and mapping.

## Write decisions

Seven of the 33 mutations remain unresolved. The five missing operations all have pending schemas. The other two have `MethodDrift` because [the getter](../M365Internals/functions/Get-M365AdminAppSetting.ps1) supports explicit GETs and [the setter](../M365Internals/functions/Set-M365AdminAppSetting.ps1) excludes both names. A merged-object description provides no field-level guidance.

| Priority | Operation and static evidence | Decision and evidence needed |
| --- | --- | --- |
| 1 | [UsersGroups.SaveCommonDVPreferences](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/users_groups.yml#L670) POST | Review this per-user setting first. The earlier blocked save sent the eight nested fields at the root. Check whether `ViewToShow` and `HasPreviouslyOptedOutOfBigMac` change together in both directions and whether the remaining fields must be preserved. The listed 200 has no response schema. |
| 2 | [MessageCenter.UpdateActivities](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/health.yml#L104) PUT | Identify one reversible activity and its target, scope, request, acknowledgement and independent readback. Both schemas are pending. Listing messages cannot establish how to change their state. |
| Hold | [AppSettings.SetM365Groups](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/app_settings.yml#L763) and [AppSettings.SetBriefing](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/app_settings.yml#L860) POST | Require a successful baseline and a save tied to each exact app path. Earlier GETs returned 404 in one tenant. The blocked Groups and Digest saves targeted other resources. Keep these views opt-in and read-only. |
| Exclude from getters | [Tenant.StartOfflineProcesses](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/tenant.yml#L248) GET and [Tenant.SACProvisioning](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/tenant.yml#L358) POST | The descriptions say these trigger background work or provisioning. Establish scope, repeat-call effects, completion signals and recovery before considering either action. The first explains why only 274 GETs count as reads. |
| Exclude from getters | [Misc.BlockGenAIRecommendationView](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/miscellaneous.yml#L870) POST | Determine whether the portal records a view or blocks a recommendation, who is affected and whether the effect can be undone. Keep it separate from Briefing and recommendation reads. |

Before adding a setter, require sanitized evidence of the baseline, smallest valid change, acknowledgement, rejected change, fresh persisted readback and restoration. Follow the [CRUD checklist](crud-review.md) for confirmation, failure and cache tests. Never infer that a GET object can be posted unchanged.

### Three unclassified POSTs

| Operation | Interpretation and decision |
| --- | --- |
| [Edge.AnalyzeReleaseNotes](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/edge.yml#L4) | Missing. Nodoc records native policy context, instructions and a JSON response. Required inputs, side effects and replay safety remain unverified. Keep it out of automated reads and writes. |
| [GraphProxy.Batch](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/graph_proxy.yml#L962) | `RouteReferenceOnly` reflects the EnhancedRestoreStatus capture plan. Manual inspection shows the [restore getter](../M365Internals/functions/Get-M365AdminEnhancedRestoreStatus.ps1) posts three fixed GET counts via the [Graph helper](../M365Internals/internal/functions/M365PortalTransport.ps1), which prefixes `/beta/$batch` with `/fd/msgraph`. Preserve that narrow use. |
| [GraphProxy.BatchV1](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/graph_proxy.yml#L369) | Missing. A beta request gives no v1.0 coverage. For either batch version, assess each inner method, target, body and individual result before classifying the operation. An outer POST alone cannot establish write support. |

### Four aliases and other proposals

The [app path map](../M365Internals/internal/data/AdminSettingDefinitions.psd1) accounts for two GET/POST pairs. Nodoc gives [OfficeOnTheWeb](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/app_settings.yml#L459) the canonical path ending in `officeonline`. The module resolves [MicrosoftLoop](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/app_settings.yml#L790) by setting name to `looppolicy`. Keep the existing routes for both verbs. These four matches provide no evidence for calling the alternate paths directly.

The [registry](../build/metadata/portal-surface-registry.json) also proposes methods for reports privacy, profile cards, Content Understanding and self-service purchases. Establish the actual method, target and writable fields for each. For agent sharing and Copilot settings, verify the specific operation and body wrapper before extending existing coverage. Treat ownerless group policy separately from guest access until a baseline can distinguish an absent policy from an unavailable one. These proposals add no confirmed mutations to the table.

## Read shortlist

The two high-confidence results are a subset of 77 missing `Read` rows. The filter requires an operation ID, a concrete path without an alias, a success schema and no pending flag. The filter cannot verify the host, query or usefulness of the response.

| Review order | Candidate | Decision |
| --- | --- | --- |
| 1 | [Billing.ListMarketplaceCategories](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/billing.yml#L743) | Nodoc lists `market`, `pricingAudience` and a string array. The earlier lab returned 500 both without parameters and with both supplied. Obtain a successful category request and verify the query and array before adding a billing view. |
| 2 | [Misc.GetIrisPlacement](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/miscellaneous.yml#L387) | Nodoc describes a no-content placement error under HTTP 200. The example values are synthetic. Require a working placement and distinguish usable `batchrsp.items` from `batchrsp.errors` before exposing results. |

### Support reads

On 2026-12-31 all [seven Support GETs](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/support.yml#L429) returned HTTP 200 in one authorized browser session on `admin.cloud.microsoft`. Four returned booleans. Feature settings, lazy loading and support vendors returned objects with the documented top-level fields. This verifies the routes in one tenant. Offline tests cover the cmdlet's projection and cache behavior. Browser extension tracking remains unchanged.

The support group includes `/api/tenantauthorization/SupportVendors` and six paths under `/api/concierge/` ending in `DefaultMinimizeSupportWidget`, `FeatureSettings`, `GetLazyLodingConfig` (observed spelling), `IsInfrequentUser`, `IsMCBubbleEnable` and `ShowGuidedSupportJourney`.

Two billing operations outside the shortlist still need separate Azure Resource Manager (ARM) context.

- [Billing.GetMarketplaceProduct](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/billing.yml#L2) is a templated GET requiring a billing account ID and a marketplace product ID. Nodoc records both 200 and 404 responses. The 404 leaves the cause and availability in other contexts unresolved.
- [Billing.CheckBillingAccountAccess](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/billing.yml#L401) is a missing `ReadPost`. Nodoc describes a brokered ARM request with an `actions` array. It returns access decisions without executing those actions.

The 12 missing `ReadPost` rows are outside the filter. Review bodies and effects individually. For example, [ListExternalGuestUsers](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/users_groups.yml#L917) documents a read-only list request but lacks a success schema, while [GetPortalSuggestions](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/search.yml#L4) explicitly leaves replay safety open.

## Existing read examples

The following examples each request one view. They require a connected admin with access to the feature. Validation for this review used offline fixtures. Availability and wire formats can vary by tenant.

```powershell
Get-M365AdminDomain -Summary
Get-M365AdminHealth -Name MessageCenterMessages -Top 25 -Skip 0
Get-M365AdminHealth -Name ServiceHealthActiveCM -RawJson
Get-M365AdminReportSetting -Name OverviewMetrics -Limit 10
Get-M365AdminReportSetting -Name InactiveUsersTeamsUsage
Get-M365AdminReportSetting -Name AdminDashboardPreferences
Get-M365AdminAppSetting -Name Microsoft365Groups
Get-M365AdminAppSetting -Name Briefing
```

The health command groups the seven [Message Center and Service Health reads](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/health.yml). Use `Get-Help Get-M365AdminHealth -Full` for the other views. Only the messages and active change management views accept paging. Reporting also includes the two OneDrive inactive usage views. Briefing and Microsoft365Groups require explicit selection to keep existing bulk reads stable.

### ID-based reads

The two new matches are [Billing.ListLicensedProductAllotments](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/billing.yml#L1154) and [GraphProxy.GetCloudAppDiscoveryAggregatedAppsDetails](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/graph_proxy.yml#L892). This review checked static coverage and offline fixtures only. Neither getter was exercised against a live tenant.

Supply an unencoded licensed product ID and an uploaded stream ID. To find a stream ID, inspect the `value` entries from `Get-M365AdminSecuritySetting -Name CloudAppDiscoveryUploadedStreams`.

```powershell
$allotments = Get-M365AdminBillingSetting -Name LicensedProductAllotments -ProductId $productId -Raw
$apps = Get-M365AdminSecuritySetting -Name CloudAppDiscoveryAggregatedAppsDetails -StreamId $streamId -Raw
```

Both commands return only the [first page](getter-inventory.md#first-page-reads-by-id). They preserve any `@odata.nextLink` without following it. Narrow allotments with any combination of `-AllotmentSourceOwnerType`, `-AllotmentSourceState` and `-AllotmentSourceType`. App details cover a fixed 90 days (`P90D`). Use `-Filter` with an unencoded OData expression, omitting the `$filter=` prefix.

### Earlier backlog additions

These 21 reads are already included in the totals. Use `-Name` to request one view. Billing defaults to `BillingModel`.

| Command | Selections |
| --- | --- |
| `Get-M365AdminBillingSetting` | `BillingModel`, `LicenseRequestSummary`, `PurchaseServiceFieldLedFlag`, `MarketplaceOfferRecommendation`, `CloudLicensingAllotments` |
| `Get-M365AdminCompanySetting` | `SharePointSiteCreationSources`, `SharePointInternalTenantSettings` |
| `Get-M365AdminMicrosoft365BackupSetting` | `BackupRestoreSolution` |
| `Get-M365AdminMicrosoftEdgeSetting` | `ConfigurationCategories` |
| `Get-M365AdminReportSetting` | `UserCount`, `DeviceCount`, `MWSUsers` |
| `Get-M365AdminSecuritySetting` | `CloudAppDiscoveryUploadedStreams` |
| `Get-M365AdminTenantSetting` | `AdminDashboardTenantSettings`, `HasObjectsWithDirSyncErrors`, `DirectorySyncManagement`, `UnifiedStorageQuotaEligibility` |
| `Get-M365AdminUserSetting` | `RememberPreferences`, `DarkMode`, `AdministrativeUnitCustomization`, `DirectoryRoleCustomization` |

The following examples read an aggregate count and inspect whether the first licensing page has more results.

```powershell
(Get-M365AdminReportSetting -Name UserCount).Value
$page = Get-M365AdminBillingSetting -Name CloudLicensingAllotments -Raw
[bool]$page.'@odata.nextLink'
```

The licensing, configuration category and uploaded stream views preserve the first response envelope and any continuation link. Categories can include entries outside Edge. The SharePoint settings view requests only DefaultSharingLinkType, DefaultLinkPermission, MajorVersionLimit and ExpireVersionsAfterDays.

### Earlier lab checks and offline tests

Read-only checks from one lab browser returned HTTP 200 for 18 of these routes, including plain-text integers for both counts. RememberPreferences and DirectoryRoleCustomization returned 204. Their typed results retain metadata and null RawData. The raw modes return no payload. The browser checks establish route behavior in one tenant. Command behavior was verified separately with offline tests.

`MWSUsers` requires an explicit `-EntityName` from a report. Its query encoding and cache isolation were tested with synthetic names. No valid report entity was available to verify that route live.

Outside the shortlist, the seven OneDrive and SharePoint usage report routes did not return usable JSON during bounded checks. A representative request redirected. Keep these separate from the directly returned count values above.

## Earlier lab observations on 2026-12-26

These observations cover one lab tenant. Reads used the signed-in admin center. For each save test, the browser tab went offline, a request handler blocked all requests, and a harmless test request confirmed the block before any form interaction. The observations below describe attempted requests. No save reached the service, so acknowledgement, persistence and rollback remain unverified.

### New dashboard

`Get-M365AdminUserSetting -Name CommonDvPreferences` corresponds to `GET /admin/api/users/getcommondvpreferences` (200). The response contained `CommonDashboardViewPreferences` and a null `CurrentViewInfo`. Switching **New dashboard** attempted `POST /admin/api/users/savecommondvpreferences` with the eight fields of the nested preferences object at the root. The request omitted both wrapper keys.

| Observed JSON type | Fields | Comparison with the fresh read |
| --- | --- | --- |
| String | `ViewToShow` | Changed |
| Boolean | `HasPreviouslyOptedOutOfBigMac` | Changed |
| Boolean | `ShowDashboardSwitcherTeachingBubble`, `DismissDynamicCommandBarTeachingBubble`, `ShouldShowDashboardHeaderTeachingBubble` | Preserved |
| Array | `EligibleDashboards` | Preserved |
| Null | `DismissProductFeedbackTopActions`, `DismissDashboardHeaderTeachingBubble` | Preserved |

The nulls describe this sample only. The [getter test](../tests/functions/Get-M365AdminUserSetting.Tests.ps1) uses synthetic values. The separate `GET /admin/api/admindashboard/preferences` (200) returned counters and dismissal flags. Keep those fields out of this save.

### Microsoft 365 Groups

Both guest checkboxes were exercised separately. Each Save attempted two requests.

- The `o365guestuser` POST included `AllowGuestAccess` and `AllowGuestsAsMembers` as booleans, consistent with the existing `GuestAccess` setting. The captures establish the field set only.
- The `OwnerlessGroupPolicy` PATCH included `isEnabled` (boolean), `notificationDurationInWeeks` and `maxMembersToNotify` (numbers), `enabledGroupIds` (array), `emailInfo` and `targetOwners` (objects), and `policyWebUrl` (string). The policy read returned 404. A guest setting change must not implicitly create or update that policy.

The panel read both `o365guestuser` and `guestUserPolicy` successfully. Neither checkbox established a write to `guestUserPolicy` or `/admin/api/settings/apps/m365groups`.

### Briefing and Digest email

The Services list and Cortana panel exposed no separate Briefing control. **Digest email** in Viva Insights attempted `POST /admin/api/services/apps/vivainsights`. The `value` object contained four booleans named `IsDashboardOptedOut`, `IsEmailOptedOut`, `IsAddInOptedOut` and `IsScheduleSendOptedOut`. The GET returned additional fields. Treat this as a separate service from Briefing.

Direct GETs to `/admin/api/settings/apps/briefing` and `/admin/api/settings/apps/m365groups` returned 404. For these two explicit selections, `Get-M365AdminAppSetting` reports a 404 as `M365Admin.UnavailableResult`. The status alone cannot establish the cause or availability in other tenants. Other errors propagate.

## Adjacent specifications

These families are outside the 330 M365 Admin operations. The evidence below comes from the archived Apps specifications.

| Family | Decision |
| --- | --- |
| [Apps inventory](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-inventory/specification/openapi.yml#L1019) | Prioritize retention within this family. The intercepted slider save used a collection POST with the settings ID and retention value. The item PATCH comes from generated client code. Verify acknowledgement, readback and restoration for the observed flow first. The [goal creation](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-inventory/specification/openapi.yml#L906) request was aborted before persistence. |
| [Apps configuration](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-config/specification/openapi.yml#L781) | A configuration rename involved two intercepted PUTs. Resolve their ordering and partial failure behavior by configuration ID. Assess the generated client's [tenant servicing rules](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-config/specification/openapi.yml#L1082) separately. |
| [Apps services](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-services/specification/openapi.yml#L246) | The [sync count POST](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-services/specification/openapi.yml#L287) queries report filters. Shard resolution may initialize state. Keep it and [feature provisioning](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-services/specification/openapi.yml#L568) out of getters. |

The refreshed extract omits Power Platform. The same nodoc revision separately documents [getOrCreate](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-power-platform/specification/business_app_platform.yml#L239) and [enrollment](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-power-platform/specification/business_app_platform.yml#L486). Keep both outside the [environment getter](../M365Internals/functions/Get-M365PowerPlatformEnvironment.ps1), which lists environments.
