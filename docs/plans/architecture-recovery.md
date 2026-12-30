# PowerShell ownership and simplification plan

Baseline on 30 December 2026 is `4b07dc5`. The first change adds offline checks and this plan. Later steps are proposed, each requiring its own decision. Keep product behavior fixed while changing ownership. Stop a step for any unapproved behavioral difference or unresolved affected consumer.

## How to review a change

Start at a public example and follow one **operation** through the implementation. For each proposed extraction, relocation or removal, record the following in a versioned family note beside this plan before changing the family.

1. Name the operation, natural owner, allowed dependencies and actual independent consumers. Include mode, direct call sites, callbacks, workers, build scripts, compatibility entry points and packaged loading. Separate setup, logging, mocks and incidental reachability from use of the operation.
2. Compare the shortest readable command-local implementation with the nearest existing public and private logic. Name the duplication removed or the concrete single-consumer constraint. Choose retain, reuse, extend, consolidate, inline, relocate or remove. Explain why the closest alternative loses. A shared verb or a short body alone tells us little.
3. Compare inputs and validation, output type and enumeration (including null, empty and singleton arrays), raw JSON, failure classification and redaction, partial results, tenant and generation drift, cache keys, expiry and Force, confirmation, request counts, side effects and resource cleanup. Mark irrelevant dimensions explicitly. Keep independent validation on both sides of a trust boundary.
4. Show a failing example of the old mistake and a passing legitimate alternative, then compare behavior on the base and candidate. For removal, inspect the actual diff and remaining references, worker selection and package manifest. A reordered inventory, changed digest or deleted decision cannot demonstrate retirement. Recheck on the rebased revision. Leave unresolved paths open.

### Where decisions belong

| Owner | Owns | Boundary |
| --- | --- | --- |
| Public command | Parameters, confirmation, feature orchestration, unique paths and payloads, requested views, errors and invalidation choices | May call cohesive feature operations and shared infrastructure. Keep a single obvious decision local. |
| Private feature file | Named shared operations with identical contracts | May use generic dispatch, cache and output. Avoid combining distinct operations behind service switches. Group by resource without file budgets. |
| Transport and connection | Origin validation, dispatch, context headers, refresh and retry safety | Take feature data from callers. Retain distinct portal, REST, Graph and Power Platform policies. No business response projection. |
| Cache | Tenant isolation, lifetime, copies and publication checks | The feature supplies its keys and decides what a write affects. Preserve guarded settings readback separately. |
| Output | Reusable typing, enumeration, serialization and safe unavailable results | No feature routing, request dispatch or resource-specific interpretation. |
| Worker and build adapters | Explicit entry points with independent compatibility and packaging tests | Exports alone do not enumerate their dependencies. |

## Work in dependency order

### 1. Establish the offline checks

Run General through `pwsh -NoProfile -File ./build/vsts-validate.ps1 -Suite General` in a disposable checkout. Keep the existing manifest, help, public HTTP and settings checks. Use the PowerShell parser on source, without executing fixtures. Exercise valid new files and invalid placement, unresolved literal module calls, shadowing, conditional declarations, inline parameters, aliases, dynamic calls, and worker and documentation dependencies. Test literal feature keys in splats as well as ordinary arguments. Prove a guard can fail when the defect is introduced into a copy of real source. Avoid a second manifest or a caller-count threshold.

Treat automated checks as a bounded subset of review. Inspect computed values, indirect callbacks, parameter binding, service-specific semantics and new mixed responsibilities manually. Check exact source changes in generic files against the table above. Preserve the release archive and import checks in `build/Stage-M365Release.ps1` and `build/Test-M365ReleaseImport.ps1`. The PowerShell package and the separately shipped MCP worker have different roots.

### What the first checks must distinguish

| Break a disposable example | Keep a legitimate example passing |
| --- | --- |
| Remove a definition with a surviving literal call, hide it in a conditional or shadow it locally | A new feature file, an inline signature and ordinary locally named functions |
| Use a computed public HTTP call or introduce an alias to sidestep the transport boundary | Existing named callbacks at their reviewed sites and qualified literal calls to valid helpers |
| Remove either worker call while leaving its lookup or fallback, or delete a documentation build dependency | Production module-scope worker calls and both catalog grouping calls |
| Put a feature endpoint, cache key, service selector or Restore interpretation into generic infrastructure | Data passed by a caller, context headers, help examples and feature-local decisions |

### Enforced scope and exception inventory

The General suite runs `tests/general/HelperOwnership.Tests.ps1` with its companion `HelperOwnership.ps1`. The positive and negative fixtures use parsed source copies. A worker integration case loads selected worker functions with an isolated fake module. Run `./build/vsts-validate.ps1 -Suite All` for both suites locally. Keep expected edges as small, readable tables beside those tests. Require a reviewed change to the table and this inventory together. On every PR the maintainer compares changed operations, callers, deleted definitions and rule changes against the merge base, even when only test policy changes. A new file under `internal/functions/features/` is feature-owned. Elsewhere require explicit classification. The loader is recursive. No generic layer may acquire a new feature dependency via a forwarding helper.

* Check the public and private function trees for direct script-scope definitions, missing literal module dependencies, local shadows of module symbols, aliases and computed command invocation. Reserve the existing verb-M365 naming convention for all top-level commands so a deleted definition leaves an identifiable call. Normalize literal qualifications. This is a structural dependency check. It does not certify runtime binding or aliases created outside these scripts. Parameter aliases are legitimate. Keep the two loader loops separate from the function trees. Bound the existing callbacks to the three section readers in AgentSetting, CopilotOverview and CopilotSetting, the settings readback and the credential provider's two handler expressions. Each is an existing operation boundary. Remove its permission with the callback. Preserve public REST as the direct HTTP adapter. Test common HTTP commands and .NET clients. Review arbitrary method calls, generated code and dynamically constructed values by hand.
* Check external dependencies from `M365AdminCache.ps1`, `M365AdminOutput.ps1` and `M365PortalTransport.ps1` by caller and callee. Cache initialization may refresh through `Update-M365PortalConnectionSettings` to pin identity. Only the two unavailable-result builders use the transport diagnostic functions for redaction and status. Only the shared portal data reader invokes the guarded settings readback assertion. Retire those edges once the respective identity, diagnostic or readback operation moves. Keep the other transport dependencies limited to current dispatch, connection, token and cache operations. Exercise the publication, diagnostic and settings suites on edge changes.
* **Output placement (retired in step 2).** Generic output has no permission to interpret offboarding IDs. A fixture moves the converter back and verifies rejection even when both calls resolve.
* **Transport tenant anchor.** Only `Invoke-M365AdminGraphRequest` owns the existing relative batch selection predicate. Pin the complete condition, including tenant validity. Reject a second branch or a broader match. The independent transport follow-up owns retirement. The context resolver and header builder may map the existing seven profiles for transport metadata. Test the exact profile sets and retain the header contracts in the surface tests. Retire those allowances with the respective mappings. For all three generic files, use explicit `-CacheKey $CacheKey` forwarding at cache calls. This allows ordinary computed headers and numeric lookup tables without inferring the meaning of every hashtable. The checks flag literal rooted paths, known relative route families, selectors and misplaced Restore identifiers. Review generated payloads, variable keys and arbitrary conditionals manually.
* Verify the actual MCP worker functions choose both private entries when available using a fake module, even with the legacy fallback present. Require catalog calls from the metadata and README functions in the sync build. Pin the two Copilot consumers in the spec coverage tests for `build/Compare-M365AdminSpecCoverage.ps1` and inspect route attribution when any path moves.

Other existing files are review-owned for now. Settings owns guarded write and section operations, catalog and MCP own their adapters, and the remaining connection, REST, portal request, sign-in and provider scripts own lifecycle or provider behavior. The maintainer must inspect their changed bodies, new dependencies and resource ownership manually. The first checks enforce structural boundaries, known literals and callback sites. They cannot decide whether a new business rule is justified. Require a separate reviewer to confirm operation-level reuse and reject new generic infrastructure disguised as a feature.

### 2. Pilot Enhanced Restore

**Decision against `4dac604`.** Keep `ConvertTo-M365AdminEnhancedRestoreStatus` as a private projection in `internal/functions/features/M365AdminEnhancedRestore.ps1`. The standalone getter calls it before publishing summary and raw entries. Backup All calls it on the raw batch for its typed bundle. Inlining would duplicate the three response IDs and the rules for failed responses, nulls, structured bodies and oversized counts. Extending generic output would couple it to Graph response IDs. The converter needs only `Add-M365TypeName` from the module. Callers retain dispatch, error handling, cache decisions and enumeration. Revert the move and its placement checks together and rerun the original ownership and Backup suites.

Trace the cold batch, the 15-minute summary and raw entries, a hit on only one entry, Force, partial failures and reconnect between publications. Backup All currently asks for raw data and projects again. Keep that pure projection unchanged. Only consider sharing a single feature result in a separate proposal after step 3. Reject any second request, different cache-hit behavior or changed raw object. Use `Get-M365AdminMicrosoft365BackupSetting.Tests.ps1`, `M365CachePublication.Tests.ps1` and `M365CacheBypass.Tests.ps1` as starting points.

Keep the exact Enhanced Restore branch of `Invoke-M365AdminGraphRequest` in `M365PortalTransport.ps1` during this move. It selects the tenant anchor for the specific relative POST batch under existing context, authorization and tenant constraints. Preserve the fallback for every near miss. Revisit only in a separate change with independent parity evidence from `PortalRequestDiagnostics.Tests.ps1`, `PortalRequestPreparation.Tests.ps1` and `RequestBodySerialization.Tests.ps1`. Retire the exception only when the feature owns equivalent selection and transport still enforces the necessary validation.

### 3. Cache lifetime decision

**Retain the existing checks at `fcb3ed1`.** The cache owns eviction at lookup. Five readers also require validity after copying. Moving that second decision into every lookup would change Intune dispatch. Removing it would return expired copies from the other readers. A new switch would move a comparison into the cache while leaving the choice at each call site. Keep token freshness independent.

[Controlled-clock tests](../../tests/functions/M365CacheLifetime.Tests.ps1) use the real tenant-scoped store and a synthetic failing transport. All views hit one tick before expiry. At or after expiry each evicts before copying and dispatches once. The table shows reads starting one tick before expiry when the clock reaches expiry during copying, and separate forced reads starting with a valid entry.

| Reader | Key after the tenant prefix | Expiry during copy | Force with failed dispatch |
|---|---|---|---|
| Portal data | Caller supplied | Dispatch once | Clear without copying |
| Directory sync | `M365AdminDirectorySyncError:List` | Dispatch once | Clear without copying |
| Groups, first page | `M365AdminGroup:Groups` | Dispatch once | Clear without copying |
| Enhanced Restore | `M365AdminEnhancedRestoreStatus` and its `:Raw` variant | Dispatch once for either view | Clear both without copying |
| Intune | `M365AdminIntuneDevice:List` | Return copied inventory | Bypass lookup and retain prior entry |
| Broker | `M365AdminAccessToken:GraphAT:main` in this fixture | Dispatch once | Copy then clear |

After expiry during copying the original entry stays in the store on failed refresh or a cache hit. When the fixture replaces the same tenant key during copying, the replacement survives by object identity. These tests isolate eviction from successful publication. Keep the isolation, bypass and publication suites for deep copies, both Restore keys, same-generation refresh, disconnect and reconnect.

The cache owner should reopen this decision only with a separate proposal for changing validity, eviction or Force cost. Require before-and-after dispatch and retention results. Reverting this characterization removes only tests and documentation.

### 4. Simplify one getter or setter family per change

* **Copilot baseline.** `Get-M365AdminCopilotOverview.ps1` and `Get-M365AdminCopilotSetting.ps1` contain identical nested `Get-PurviewAIBaselineSummary` definitions. Each captures a tenant ID from its parent. Compare a single Copilot-owned operation taking explicit tenant, caller-selected key and Force with keeping the two copies. Separate header construction from dispatch, error handling and projection. Preserve the timing of tenant capture. Prefer sharing only the matching parts if both call sites retain independent cache keys, fresh per-request IDs, tenant headers, reconnect termination, unavailable results and output shapes. The generic portal read already dispatches the request. It should not learn how to build Copilot headers. Test both public views together, including a failure in only one view. Compare request attribution from `build/Compare-M365AdminSpecCoverage.ps1` before and after moving any literal path. Preserve both public consumers and the registry projection.
* **Viva and Backup.** [Retain the separate operations](#viva-and-backup-decisions) after comparing named and All reads on `40f3627`.
* **Settings writes.** [Share the Office Online read profile](#settings-write-decisions) through the existing setting definition. Retain the distinct write flows.
* **Transport parameters.** [Keep serialization local to each transport](#transport-parameter-decisions) and set each body’s content type once.

#### Viva and Backup decisions

**Viva.** Keep `Get-M365AdminTenantAccountSkus` for TenantSetting and Viva All. They share the tenant key and annotate copies of SKU objects for default output. Standalone Viva AccountSkus uses `Get-M365AdminSettingSection` with its own key, no Viva headers and a tenant-specific unavailable result for null. Modules, Roles and GlintClient use Viva headers. In a disposable copy, forcing standalone SKUs to clear the tenant key broke the mixed-view test in `M365SettingSectionOutput.Tests.ps1`.

A command-local indexed table removed repeated paths and passed the runtime examples. However, `Compare-M365AdminSpecCoverage.Tests.ps1` lost the Viva GET attribution for `/admin/api/tenant/accountSkus`. Keep the explicit paths. Reconsider the table when the coverage builder can attribute indexed section reads and tests prove the exact mappings. Verify headers, exact type names, nulls, nested arrays, raw rows and JSON before changing either family.

**Backup.** All and AzureSubscriptionPermissions already share subscription discovery and per-ID permission reads. Replacing the whitespace guard with a truth check issued an extra request in `Get-M365AdminMicrosoft365BackupSetting.Tests.ps1`. All needs one raw restore batch for both the bundle and its projection. The named restore reader selects its own representation. BackupRestoreSolution stays outside All and preserves top-level arrays. The MCP worker's `backup_service_status` uses that named view with Force and reads the typed wrapper's RawData.

Keep the command-local calls and endpoint labels. A common dispatcher would need separate rules for permission fan-out, representation and array handling. A path table alone would leave those decisions intact. The getter maintainers should revisit repeated literals when a route changes, checking request attribution, endpoint labels, mixed warm and forced reads, and the installed worker contract.

#### Settings write decisions

**App settings.** The getter and the setter's uncached baseline both need Office Online headers. Resolve `OfficeOnline` through its existing alias to `Microsoft365OnTheWeb` and use the definition's `ReadHeaderProfile`. Keep the original selector for the cache key, output and forced readback. The write has its own headers. Keep Boolean Store normalization in the setter, after the generation check and before the existing merge. A Store switch in the common payload helper would make it interpret app data.

**Other full-document writes.** AgentFrontierAccess, CompanySetting, CopilotPinPolicy, Microsoft365GroupSetting, PeopleSetting and SecuritySetting already share `Get-M365AdminSettingsWritePayload`. All seven full-document setters prepare the baseline before confirmation and use `Invoke-M365AdminSettingsWrite` for one confirmed request, successful tenant invalidation and optional pinned readback. Keep confirmation text and readback selection in each command.

**Dedicated flows.** UserOwnedAppSetting confirms each change independently and invalidates the captured tenant once even after partial success. CopilotConnector resolves identity, compares the gallery before confirmation and can read back an unchanged result. Neither fits the single-document write contract. Revisit with the setter maintainers if these sequences converge. Verify preview and decline, request counts, tenant and generation drift, partial failure, cache retention, and null and array results before combining paths.

#### Transport parameter decisions

**Portal and Graph.** With a body, Portal defaults to JSON but forwards the original object when the caller explicitly binds a content type, including `application/json`. Graph compresses non-string bodies as JSON even with an explicit type. REST checks whether the type matches JSON. Keep those rules separate. A common serializer would need to distinguish binding, encoding and compression. Retain the depth and warning checks. Verify strings, omitted bodies, explicit nulls, arrays and explicit media types in `RequestBodySerialization.Tests.ps1`.

**Consumers.** In the module and tags v0.1.0, v0.1.1 and v0.2.0, Enhanced Restore is the sole direct Graph caller. It posts a relative batch. The MCP worker uses the public getter. The older documentation build defined its own Graph stub. Tests exercise alternate URI, header and method paths independently. They do not establish product demand. Leave the exact tenant-anchor exception and related parameters intact pending a separate review of the fallback and compatibility requirements by the transport maintainer.

**Power Platform.** AppEnvironmentGroup, Environment and RuleBasedPolicy use GET. ManagedApp owns the inventory query and supplies `-Query` to select POST. Retain this distinction and the shared response handling. Revisit if a second query format needs different serialization. Verify the four public paths in `PowerPlatformRead.Tests.ps1`.

### 5. Finish the ownership audit

At baseline the literal module scan found 81 exports, 146 private top-level functions and 49 with one direct caller. These are leads only. Inventory each affected family before its step, then reconcile the remainder here. Rebuild the list on the implementation base using the manifest and recursively parsed function scripts. Resolve names case-insensitively within lexical scope, record direct callers separately from transitive roots, then inspect operation-specific arguments, splats, script blocks, aliases and external registrations. Reconcile all helpers by family, including high fan-in infrastructure. The browser, credential and phone scripts together account for 39 of the 49 single-caller candidates. Schedule separate reviews by family. Examine resource cleanup, cancellation, error redaction and provider-specific contracts using offline fixtures. Keep provider boundaries unless parity is demonstrated. Include the remaining connection, settings, output, adapter and provider helpers regardless of caller count.

Track open questions and disposition with evidence alongside each family. Close the audit when every operation has an owner and a reviewed disposition or an explicit deferred risk with a trigger.

* Retain the catalog group helpers shared with `build/Sync-CmdletDocumentation.ps1` and the public SSO compatibility wrapper. Test generated documentation, binding, defaults and staged exports.
* Retain both `M365McpBridge.ps1` entries consumed by `mcp/worker.ps1`. Compare the legacy domain fallback against supported older packages. Require the MCP maintainer to document the supported minimum in `mcp/README.md` and test both old and new pairings. Remove only after the supported minimum contains the bridge and installed-worker tests prove array and identity parity. Check the worker actually selects the bridge when present.
* Investigate `Get-M365PhoneSignInJsonResponseObject` and `Test-M365PhoneSignInRemoteNgcChallengeSent` separately. Literal module traversal found no root. Require dynamic, build and packaging evidence before any retirement. Preserve existing compatibility until resolved.

## Delivery and rollback

For each change isolate one responsibility on current main. Record old and new failure fixtures, targeted checks, full General and Function results on the repository's pinned matrix, selected integration results and independent review of ownership, reuse and behavior separately. Run General on 7.6.6 and Function on 7.6.6 and 7.7.0 including for step 1. Record exact tool versions and SHAs. For product changes use the same synthetic fixtures on both revisions. Compare ordered request and side-effect traces, cache state, errors, streamed types and serialized results, normalizing only named volatile fields. Track deferred risks in the family note with owner and reopening condition. Revert dependent changes in reverse order on drift. Rehearse restoring the converter and its placement rule together, then rerun the affected suites and staged import. Never weaken tests to make a relocation pass. Use synthetic data and safe assertion labels. No live access, release or authentication changes are part of the first change.
