# Milestone 3 connection qualification

Qualification ran in order on `paseo-lxc` using PowerShell 7.6.6. Remote `main` was checked before testing each provider. M365's initial baseline included the connection-replacement fix in #28. The historical M365 qualification used `b536644` after #29 landed. Purview used `2345566`, and XDR used `de6b04b`. The offline verification below also used M365 main at `92bf589`, which includes #30 and #31.

The existing evidence included M365's recovery fixture and shared MCP read receipt, Purview's identity and browser qualification receipts, and XDR's connection, cache, and documented live test suites. Purview's Windows receipt covers cold sign-in and warm profile reuse across fresh processes with same-session identity and device-health reads. Its earlier Linux receipt covers reuse of an existing profile. Those receipts are historical evidence. The new Purview and XDR results below are offline fixtures.

- [M365 connection-replacement fix](https://github.com/MSCloudInternals/M365Internals/pull/28) and [shared MCP lab receipt](https://github.com/MSCloudInternals/M365Internals/blob/b536644/mcp/README.md#lab-qualification)
- [Purview browser qualification](https://github.com/MSCloudInternals/PurviewInternals/blob/2345566/build/purview-browser-qualification.md) and [Windows qualification](https://github.com/MSCloudInternals/PurviewInternals/blob/2345566/build/purview-track-a-qualification.md)
- [XDR test policy and live test procedure](https://github.com/MSCloudInternals/XDRInternals/blob/de6b04b/tests/readme.md) and [cmdlet documentation validation](https://github.com/MSCloudInternals/XDRInternals/pull/145)

| Provider | Entry point | Transition | Expected result | Observed result | Evidence |
| --- | --- | --- | --- | --- | --- |
| M365 | Direct module | Initial connection | Publish A with an empty policy cache | A active. The first policy read populated A's entry. | Fixture |
| M365 | Direct module | Same-account refresh | Keep A and its cached policy | A and its session ID stayed active and the routing header refreshed. The cached policy was returned without another policy request. | Fixture |
| M365 | Direct module | Failed replacement | Preserve A and its cache, including when candidate validation mutates a copy of the active session | Both independent and reused-session candidates failed. A's metadata and cached policy remained available. A forced policy read also returned A's data. | Fixture |
| M365 | Direct module | Same-tenant account switch | Publish B, clear old policy cache, read only B | B was active, the old cache entry was absent, and the first read returned B's policy. | Fixture |
| M365 | Worker-isolated MCP | Initial connection | Verify A and start with clean worker state | Both verdicts verified. The active principal and first domain read matched A. | Stdio fixture |
| M365 | Worker-isolated MCP | Same-account reconnect | Verify A in a fresh worker with clean worker state | A remained active and the worker-local fixture cache restarted. In-place refresh is outside the explicit MCP connect model. | Stdio fixture |
| M365 | Worker-isolated MCP | Failed replacement | Retain A and its worker-local state | The candidate failed. The original worker still returned A and advanced its prior read state. | Stdio fixture |
| M365 | Worker-isolated MCP | Account switch | Publish verified B with clean worker state and B-only reads | The active principal was B and the domain list contained only B's fixture row. | Stdio fixture |
| M365 | Worker-isolated MCP, local software passkey | Initial connection and representative read | Independently match the selected principal and complete a read on the verified session | Global Reader principal matched. Account and resource-tenant verdicts were verified. One current-user row and three domain rows returned. Status stayed verified after the reads. | Historical live smoke on `paseo-lxc` |
| Purview | Direct module | Initial connection | Publish A with an empty access-token cache | A was active. The cache started empty and the device-health read returned A's fixture count. | Fixture |
| Purview | Direct module | Same-account refresh | Keep A, the connection revision, and the token cache | A, its revision, and the seeded cache entry remained active. | Fixture |
| Purview | Direct module | Failed replacement | Preserve A, its revision, and its cache, and keep reads usable | The rejected candidate preserved all three. The device-health read still returned A's count. | Fixture |
| Purview | Direct module | Same-tenant account switch | Publish B on a new revision, clear the token cache, and read only B | B became active, the revision changed, the token cache cleared, and all five device counts came from B. | Fixture |
| Purview | Shared worker-isolated MCP | Initial connection | Verify A, serve A's data, and create a worker-local audit cursor | Verified status, device-health count, and an audit cursor. | Stdio fixture |
| Purview | Shared worker-isolated MCP | Same-account reconnect | Start a verified worker for A and invalidate old cursors | Reconnect verified, the prior cursor was rejected, and the eDiscovery read returned only A's case (`case-one`). In-place refresh is outside the explicit MCP connect model. | Stdio fixture |
| Purview | Shared worker-isolated MCP | Failed replacement | Preserve A's verified worker and pending cursor | The replacement failed. The old cursor still returned the second audit page from A's worker. | Stdio fixture |
| Purview | Shared worker-isolated MCP | Account switch | Start a verified worker for B, invalidate A's cursor, and read only B | Prior cursor was rejected and the eDiscovery read returned only B's case. | Stdio fixture |
| XDR | Direct module | Initial connection | Publish A's cookie session, start with no cached schema, and cache the first read | A's cookie was active. Two reads used one request. | Fixture |
| XDR | Direct module | Same-account XSRF refresh | Keep A, its tenant routing headers, and the schema cache | A's cookie and cached schema survived and the XSRF token refreshed. The `x-tid` routing header was missing after refresh. | Failing fixture |
| XDR | Direct module | Failed replacement | Reject candidate and preserve A's usable session and cache | Candidate XSRF bootstrap failed after replacing the active cookie. A cached read still returned A's schema, while a forced read failed. | Failing fixture |
| XDR | Direct module | Same-tenant account switch | Publish B and read only B's data | B's cookie became active. The default schema read still returned A's cached result. A forced read returned B's result. | Failing fixture |
| XDR | Direct module | Cross-tenant switch control | Use the new tenant's schema cache partition | The default read fetched B's schema from the new partition. | Fixture |
| XDR | Worker-isolated MCP | All | Outside the provider's connection model | The shared MCP exposes M365 and Purview. XDR's direct cookie connection also supplies no equivalent same-session account verdict. XDR fixture account checks use synthetic cookie markers. | Source inspection |

The historical live smoke used the operator-approved Global Reader and the private local passkey selection. The current-user principal was compared privately before reading domains. The domain list needed no additional role. A live A-to-B switch requires a second approved identity and a current-user read immediately after switching in the same module process or MCP server. A same-tenant domain list can be identical for both accounts, so it cannot establish account isolation on its own. Live same-account refresh and failed replacement also remain fixture-only for this milestone. Neither requires a second principal simply to show that A is retained.

## Main verification and follow-up

- [M365 #30](https://github.com/MSCloudInternals/M365Internals/pull/30) fixes connection binding in a fresh PowerShell process. The regression launches a child process with only the M365 module imported and checks that an intentionally missing browser reaches the expected browser discovery diagnostic before a profile is created. This is an offline startup check.
- [M365 #31](https://github.com/MSCloudInternals/M365Internals/pull/31) records separate historical Global Reader probes. Configurations returned inventory fallback after transient failures. The Account Linking tile was absent in the tested session and no direct read was established. See the [Configurations findings](../../KNOWN_ISSUES.md#search--intelligence) and [Account Linking findings](../../KNOWN_ISSUES.md#weakly-mapped-or-unstable-surfaces).
- [M365 #26](https://github.com/MSCloudInternals/M365Internals/pull/26) covers [#11](https://github.com/MSCloudInternals/M365Internals/issues/11). The merged cmdlet forwards an opaque `-PageToken` for Groups, caches pages separately, and preserves default, raw, and JSON single-page outputs. The PR records a historical live traversal through a terminal null token. #11 is closed. [Gallery publication (#10)](https://github.com/MSCloudInternals/M365Internals/issues/10) is deferred.

Offline replay on M365 main at `92bf589` used Node 24.22.3 for MCP. Counts are passing tests.

| Suite | Pester | PowerShell 7.6.6 | PowerShell 7.7.0 |
| --- | --- | ---: | ---: |
| Browser diagnostics, including #30 cold startup | 6.2.0 | 8 | 8 |
| Groups pagination, including #26 continuation | 6.2.0 | 8 | 8 |
| Portal surface consistency, including #31 fallback | 5.7.1 | 35 | 35 |
| M365 direct recovery with fixture patch | 6.2.0 | 7 | 7 |
| Shared MCP stdio with fixture patch | — | 6 | 6 |

The surface consistency suite uses two legacy `Assert-MockCalled` assertions that failed with Pester 6.2.0 on both runtimes. With Pester 5.7.1, both passed.

The XDR failures in the table describe the pinned baseline. As of November 28, 2026, the existing XDR PRs were open and each head passed its GitHub `validate` check.

| Baseline gap | Existing PR | Checked head |
| --- | --- | --- |
| Failed replacement leaves the prior connection unusable | [#167](https://github.com/MSCloudInternals/XDRInternals/pull/167) | `496dd87911156d0654fc04026cc53d2c8d666097` |
| Same-tenant switch serves data from the prior account's cache | [#168](https://github.com/MSCloudInternals/XDRInternals/pull/168) | `f528dcf31c6eb3fc17cad62c903ce5f5ac445478` |
| XSRF refresh drops a tenant routing header | [#169](https://github.com/MSCloudInternals/XDRInternals/pull/169) | `61fa4bba26ed62daa7818f82c4694c8662974907` |

## Replay

Use disposable source snapshots at the revisions above. Resolve the fixture paths from this document before switching to the snapshots. All fixtures use synthetic data. The shared MCP exercises the real Node server and worker processes with a fixture provider module. Its M365 domain marker models worker-local cache lifetime. The real M365 policy cache is tested through the direct module.

- **M365 direct** uses the repository's PowerShell 7.6+ floor. Apply [the fixture patch](m365-recovery-fixtures.patch) to M365, then run `Import-Module Pester -RequiredVersion 6.2.0 -ErrorAction Stop; Invoke-Pester ./tests/functions/PortalConnectionRecovery.Tests.ps1 -CI` from the snapshot root in a fresh PowerShell process. The fixture suite passed 7 cases.
- **Shared MCP** uses the same patch. In `mcp`, run `npm ci` and `npm test` with Node 24 and working child-process stdio. Set `MSCI_PWSH` to the absolute path of the PowerShell executable under test before running `npm test`. The suite passed 6 tests.
- **Purview direct** uses its pinned Pester 6.2.0 runner. Copy [the Purview fixture](Purview.Recovery.Tests.ps1) into the sibling snapshot's `tests/functions` directory, then run `pwsh -NoProfile -NonInteractive -File ./tests/pester.ps1 -Output Normal` with loopback sockets available. On PowerShell 7.6.6 the full suite passed 592 cases, including the added qualification. The repo also validates PowerShell 7.7.0 in CI.
- **XDR direct** uses the repo's offline runner on PowerShell Core 7.6.6 with Pester 6.2.0. Copy [the XDR fixture](XDR.Recovery.Tests.ps1) to `tests/functions/Milestone3Recovery.Tests.ps1` in a disposable snapshot. Run the following from the snapshot root. The run returned 70 passed, 3 failed, and 2 platform-specific skips. The existing cache and connection suites passed.

```powershell
Import-Module Pester -RequiredVersion 6.2.0 -ErrorAction Stop
./tests/pester.ps1 -TestGeneral $false -Output Normal -Include @(
    'Connect.Tests.ps1'
    'CmdletOutputAndCaching.Tests.ps1'
    'Set-XdrCache.Tests.ps1'
    'Milestone3Recovery.Tests.ps1'
)
```

For the merged M365 startup regression, use an unpatched `92bf589` snapshot. Start the chosen PowerShell executable with `-NoProfile -NonInteractive` and run the following from the snapshot root. The repository runner imports the module for the parent Pester process, which then starts the isolated child.

```powershell
Import-Module Pester -RequiredVersion 6.2.0 -ErrorAction Stop
./tests/pester.ps1 -TestGeneral $false -Output Normal -Include 'Connect-M365Portal.BrowserDiagnostics.Tests.ps1'
```
