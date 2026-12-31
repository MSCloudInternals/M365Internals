# CRUD review and module health plan

The December 2026 review starts at M365Internals `e8affaa`. The manifest exports nine settings setters. The generic REST command accepts multiple methods and needs separate transport tests. A read endpoint alone gives no evidence that create, update or delete is supported.

## Point release plan

1. Make partial updates recoverable for operators of [user-owned apps](settings-lifecycle.md#userownedappsetting). The three independent writes can leave different settings applied. Keep progress in this setter. The shared full-document writer handles one request and cannot know which prompts the operator declined. Ship the error contract, its tests and its documentation together. Revert them together if callers lose the original failure or successful output changes.
2. Evaluate [common dashboard preferences](nodoc-coverage.md#new-dashboard) next. The blocked browser request establishes the proposed body only. Before adding a setter, require an approved reversible lab change, acknowledgement, rejection evidence, fresh readback and verified restoration. Leave create and delete out until a resource has a demonstrated lifecycle.

## Decisions from the sibling modules

| Evidence | M365 decision | Verification |
| --- | --- | --- |
| XDRInternals [shared transport](https://github.com/MSCloudInternals/XDRInternals/pull/286) and [architecture tests](https://github.com/MSCloudInternals/XDRInternals/pull/287) | Keep requests in the existing helpers. Check exported mutators for both enabled confirmation support and a call on the public cmdlet. | [ShouldProcess tests](../tests/general/ShouldProcess.Tests.ps1) catch missing declarations and calls. Exercise each write branch with mocks to verify control flow. |
| PurviewInternals [connector lifecycle](https://github.com/MSCloudInternals/PurviewInternals/pull/143) and [accepted domains](https://github.com/MSCloudInternals/PurviewInternals/pull/144) | Review each operation with its getter. Preserve values the projection cannot interpret. | For StoreAccess, verify that an Enabled string of `"false"` yields Boolean false. Compare direct and grouped output, null, unfamiliar values and both raw views. |
| M365Internals [settings baselines](https://github.com/MSCloudInternals/M365Internals/pull/118) | Keep full-object updates separate from targeted writes. | Start from a fresh object, reject invalid baselines and verify unrelated fields survive. Test targeted writes against their own payload contract. |

## Review sequence

1. **Establish evidence.** Record the resource, supported operation, method, path, identity, request shape, success response and failure response using sanitized fixtures. Check the [surface registry](../build/PortalSurfaceRegistry.ps1) and existing commands for overlap. Leave unsupported operations out of the exports.
2. **Design the public contract.** Use an approved verb and a singular noun. Specify how a getter selects a unique target. Reject ambiguous identities. Distinguish omitted fields, explicit false, zero and null. Document default output, raw output, confirmation target and any readback. Use high confirmation impact for destructive removal.
3. **Test the lifecycle offline.** For each supported operation, assert exact request counts and bodies. Allow necessary preflight reads during `-WhatIf`. For a pending change with `-PassThru`, verify zero writes, tenant-wide cache clears and post-write reads during preview. Cover success, no change, rejected input and partial failure separately. After a successful change, invalidate affected data and check fresh readback. Test a multi-step failure after the first successful update.
4. **Check integration.** Update help, manifest, registry and command tests together where applicable. Run `./tests/pester.ps1` in fresh PowerShell 7.6 and 7.7 processes with Pester 6.2.0. Inspect failures, discovery errors and skipped cases. Compare against the same base and runtime when investigating a regression.
5. **Decide on merge.** Have independent reviewers inspect output compatibility, write behavior and test quality. Record findings against the candidate, reproduce disputed cases, and rerun affected suites after fixes. Require passing PR checks and resolution of blocking findings before merging.

## Where a new endpoint belongs

Extend an existing getter with a `-Name` view when the endpoint serves the same administrative task, uses the same identity and permission scope, and fits the command's parameters, paging and output conventions. Check the [getter inventory](getter-inventory.md) before adding a request. Include the view in `All` only when its cost, availability and failure behavior suit the default bundle. Keep expensive or opt-in reads explicit. A distinct resource identity, paging model or write lifecycle can justify a separate command. A shared URL prefix alone is insufficient.

Keep `[OutputType()]` and `.OUTPUTS` aligned with the objects callers receive. Check the default and named views, `-Raw`, `-RawJson` (a string) and setter `-PassThru` where supported. Verify pipeline enumeration with zero, one and multiple rows before declaring an array type. Use a specific type or PowerShell type name when stable, and document variable provider shapes and cases with no output. Test the emitted values and types whenever a branch changes.

## Shared settings flows

- **Reads.** Company, People and Viva use [Get-M365AdminSettingSection](../M365Internals/internal/functions/M365AdminSettings.ps1) for sections where only a null response means tenant-specific unavailability. The helper propagates errors and preserves false and zero. Preserve each view's path, cache key, headers, `-Force` behavior and unavailable message. Keep aliases, projections and bundle composition in the getter.
- **Boolean properties.** PowerShell treats the nonempty string `"false"` as true in a Boolean cast. Recognize supported Boolean strings explicitly and preserve unknown values, null and raw data. The [architecture guardrails](../tests/general/ArchitectureGuardrails.Tests.ps1) flag direct property casts and literal Boolean `-as` conversions. Exercise projections with fixtures too, since a value can pass through a local variable.
- **Full-object writes.** The seven setters capture the connection, fetch a fresh baseline, validate and merge supplied fields, then call `$PSCmdlet.ShouldProcess` in the public command. After confirmation, [Invoke-M365AdminSettingsWrite](../M365Internals/internal/functions/M365AdminSettings.ps1) rechecks the connection and submits the merged document. Only success clears the original tenant's cache. Return the write response or use guarded, forced readback for `-PassThru`. Keep connector gallery edits and independent user-owned app toggles on their [specialized paths](settings-lifecycle.md) for no-ops and partial failures.

## Review results

- [PR #124](https://github.com/MSCloudInternals/M365Internals/pull/124) corrected StoreAccess projection and exercised pending changes under preview across all nine setters. Extend the static verb list and add behavior tests when introducing new mutation verbs.
- The [settings lifecycle matrix](settings-lifecycle.md) maps all nine setters to their request shapes, failure paths and readback behavior. It distinguishes pending changes from connector no-ops and multi-step partial updates.
- The [getter inventory](getter-inventory.md) records which requests can share code, which paging contracts differ and how to reproduce the before-and-after measurements.
- The [projection tests](../tests/functions/Get-M365AdminOutputContracts.Tests.ps1) exercise deserialized scalar, array and object responses. Test both the raw value and the projected view when extending a getter.
