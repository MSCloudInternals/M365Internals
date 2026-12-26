# CRUD review and module health plan

The December 2026 review starts at M365Internals `e8affaa`. The manifest exports nine settings setters. The generic REST command accepts multiple methods and needs separate transport tests. A read endpoint alone gives no evidence that create, update or delete is supported.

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

## Review results

- [PR #124](https://github.com/MSCloudInternals/M365Internals/pull/124) corrected StoreAccess projection and exercised pending changes under preview across all nine setters. Extend the static verb list and add behavior tests when introducing new mutation verbs.
- The [settings lifecycle matrix](settings-lifecycle.md) maps all nine setters to their request shapes, failure paths and readback behavior. It distinguishes pending changes from connector no-ops and multi-step partial updates.
- The [getter inventory](getter-inventory.md) records which requests can share code, which paging contracts differ and how to reproduce the before-and-after measurements.
- The [projection tests](../tests/functions/Get-M365AdminOutputContracts.Tests.ps1) exercise deserialized scalar, array and object responses. Test both the raw value and the projected view when extending a getter.
