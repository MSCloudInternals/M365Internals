# Internal Functions

The module dot-sources every `.ps1` file in this folder. During import, it initializes `$script:m365SettingsReadbackContext` to `$null` without a separate initialization script. Keep these helpers private and out of the manifest exports.

Group closely related helpers in a script named for their shared domain. Keep unrelated helpers separate.

- `M365AdminSettingsWrite.ps1` captures the write context, reads the baseline, merges the payload, and validates and runs readback.
- `M365AdminCache.ps1` copies cache values and gets, sets, and clears entries.
- `M365AdminOutput.ps1` handles result shaping and output selection.
- `M365AdminCommandCatalog.ps1` defines catalog groups and assigns commands to them.
- `M365PortalConnection.ps1` checks connection generation, tenant conflicts, and portal responses, updates connection settings and freshness, resolves tenant and shell identity, and copies web sessions.

Give each helper a unique top-level function name and its own comment-based help. The help tests use the PowerShell AST to discover top-level functions regardless of filename. Public commands in `../../functions` still use one matching file per command.

Five private scripts have per-file limits for missing help in [Help.Tests.ps1](../../../tests/general/Help.Tests.ps1). The limit is zero everywhere else. When you document a legacy helper, lower that script's limit by one. The helper automatically joins the full help checks.
