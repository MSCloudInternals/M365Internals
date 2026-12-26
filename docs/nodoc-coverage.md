# Reviewing nodoc coverage

The December 2026 review compared [nodoc fe8abf6](https://github.com/nathanmcnulty/nodoc/tree/fe8abf6/specifications/nodoc-m365-admin/specification) with M365Internals starting at `edb20ad`. The M365 Admin specification lists 275 GET, 53 POST and two PUT operations. Several POST operations perform reads. The bundle documents no DELETE method.

## Reproduce the comparison

From the module repository, point the comparison at the directory containing the split M365 Admin YAML files. Use the same nodoc revision to compare two module revisions.

```powershell
$report = ./build/Compare-M365AdminSpecCoverage.ps1 -PassThru -SpecRoot ../nodoc/specifications/nodoc-m365-admin/specification
$report.Summary.CoverageCounts
$report.Details | Group-Object OperationKind, CoverageStatus | Select-Object Count, Name
$report.Details | Where-Object OperationId -eq 'UsersGroups.SaveCommonDVPreferences' | Format-List
```

The tool inspects the split nodoc format and recognizable PowerShell request patterns. It compares paths independently of query values. Dynamic expressions, body-specific operations and descriptions in external schema references require manual review. The JSON reports are written under `TestResults/Artifacts`.

| Evidence in the report | How to interpret it |
| --- | --- |
| Implemented or Alias | A command makes the request directly or through a resolved route. Inspect MappedCmdlets and MappingSources. |
| RouteReferenceOnly or ProposedWriteOnly | A route reference or planned write exists without a matching implementation. |
| MethodDrift | Another method uses this path. For example, Briefing supports a GET but its POST is still pending. |
| MissingFromRegistryAndCode | The comparison found no matching route. Review the high-confidence shortlist for concrete reads with a documented response. |

Treat matches as a starting point for review. Check the method, selector, route, body and expected output in the exported command. Verify the same request in a mocked test. A route in a capture plan may describe a proposed experiment. An operation with a pending schema may still support an opaque read. The [CRUD checklist](crud-review.md) describes the additional evidence needed for a write.

## Reads added in this review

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

## Read backlog follow-up

Against the same nodoc revision, the comparison at `40b233f` identified 197 direct implementations and four aliases. This wave adds 21 direct reads across eight commands, bringing the totals to 218 direct implementations and four aliases. The high-confidence shortlist drops from 30 to nine. Static coverage cannot establish availability or completeness of the returned data.

Use `-Name` to request one view. Existing default and `All` requests remain unchanged. The new billing command defaults to `BillingModel`.

| Command | New selections |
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

### Verification and outstanding decisions

Read-only checks from one lab browser returned HTTP 200 for 18 of these routes, including plain-text integers for both counts. RememberPreferences and DirectoryRoleCustomization returned 204. Their typed results retain metadata and null RawData. The raw modes return no payload. The browser checks establish route behavior in one tenant. Command behavior was verified separately with offline tests.

`MWSUsers` requires an explicit `-EntityName` from a report. Its query encoding and cache isolation were tested with synthetic names. No valid report entity was available to verify that route live.

| Remaining shortlisted reads | Decision |
| --- | --- |
| Seven [support operations](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/support.yml) | Their declared server is admin.microsoft.com. The module's supported origin is admin.cloud.microsoft. Verify supported routing before exposing these reads. |
| Marketplace categories | The lab returned 500 both without query parameters and with a market and pricing audience. Obtain a successful catalog request before adding these parameters. |
| IRIS placement | The [recorded example](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/miscellaneous.yml#L380) reports a placement error inside HTTP 200. A working selector and response are still needed. |

Outside this shortlist, the seven OneDrive and SharePoint usage report routes did not return usable JSON during bounded checks. A representative request redirected. Keep these separate from the directly returned count values above.

## Settings observed on 2026-12-26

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

## Write decisions

| Candidate | Evidence and next decision |
| --- | --- |
| [Common DV preferences](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/users_groups.yml#L665) | The blocked save used the nested object. Verify the two changed fields in both directions and confirm acknowledgement, persisted readback and restoration before adding a setter. |
| [Groups and Briefing](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/app_settings.yml#L736) | The specification describes merged objects without identifying writable fields. Both names remain outside the app setter. Groups guest policy uses a separate resource. |
| [Message Center activity](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/health.yml#L99) | The PUT request and response are pending. A message list provides no evidence of which activities can be saved. |
| [Recommendation view](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/miscellaneous.yml#L870) and [SAC provisioning](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/tenant.yml#L358) | Neither action defines a reversible settings update. Keep these out of the recommendation and eligibility getters. |
| Reports privacy, profile cards, Content Understanding and self-service purchases | The [registry](../build/metadata/portal-surface-registry.json) lists multiple candidate methods. Establish which fields, if any, can be changed and how to verify the outcome before extending an existing noun. |
| Agent sharing, Copilot settings and ownerless group policy | Proposed wrappers and read paths leave item identity, validation and persistence unresolved. An absent policy also needs a way to distinguish unconfigured from unavailable. |

For each pending update, retain a sanitized example of the initial state, the smallest valid change, its acknowledgement, a rejected change and a fresh read showing the result. Record the scope and restoration procedure. Never infer that a full GET object can be posted back unchanged.

## Adjacent specifications

| Family | Decision |
| --- | --- |
| [Apps inventory](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-inventory/specification/openapi.yml#L1019) | Retention is the strongest candidate. An intercepted collection POST includes the settings ID and retention in days. Confirm persistence and acknowledgement before choosing between collection POST and item PATCH. Goal creation was intercepted before persistence. |
| [Apps configuration](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-config/specification/openapi.yml) | Deployment configuration and servicing rules use a separate provider. Keep configuration identity and lifecycle separate from M365 admin app settings. |
| [Apps services](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-apps-services/specification/openapi.yml) | Shard resolution and sync counts are reads. Feature provisioning can change state and must stay outside a getter. |
| [Power Platform](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-power-platform/specification/business_app_platform.yml#L239) | The existing environment getter lists environments. Keep getOrCreate and enrollment out of its read path. Neither establishes a general environment creation or removal contract. |
