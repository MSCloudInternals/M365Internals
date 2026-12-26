# Internal Functions

The module dot-sources every `.ps1` file in this folder. During import, it initializes `$script:m365SettingsReadbackContext` to `$null` without a separate initialization script. Keep these helpers private and out of the manifest exports.

Group closely related helpers in a script named for their shared domain. Keep unrelated helpers separate.

- `M365AdminCache.ps1` copies cache values and gets, sets, and clears entries.
- `M365AdminCommandCatalog.ps1` defines catalog groups and assigns commands to them.
- `M365AdminOutput.ps1` shapes typed results and bundles, builds unavailable results, summarizes Enhanced Restore counts, and selects the output format.
- `M365AdminSettings.ps1` initializes the readback context, resolves app setting paths, captures the write context, reads the baseline, merges the payload, and validates and runs readback.
- `M365McpBridge.ps1` captures portal context and reads the domain list for the MCP worker.
- `M365PortalConnection.ps1` checks connection generation, tenant conflicts, and portal responses, updates connection settings and freshness, resolves tenant and shell identity, and copies web sessions.
- `M365PortalTransport.ps1` validates portal URIs, builds request headers, handles cached portal reads and Graph requests, shares Power Platform reads through `Invoke-M365PowerPlatformRead`, and extracts safe failure details.

Give each helper a unique top-level function name and its own comment-based help. The help tests use the PowerShell AST to discover top-level functions regardless of filename. Public commands in `../../functions` still use one matching file per command.

Five private scripts have per-file limits for missing help in [Help.Tests.ps1](../../../tests/general/Help.Tests.ps1). The limit is zero everywhere else. When you document a legacy helper, lower that script's limit by one. The helper automatically joins the full help checks.
