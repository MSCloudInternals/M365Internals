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

## Write decisions

| Candidate | Evidence and next decision |
| --- | --- |
| [Common DV preferences](https://github.com/nathanmcnulty/nodoc/blob/fe8abf6/specifications/nodoc-m365-admin/specification/users_groups.yml#L665) | The getter returns dashboard and teaching-bubble state. Establish whether save takes the complete envelope, a nested object or a delta. A successful read of AdminDashboardPreferences does not establish the save contract. |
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
