# Internal Functions

The module dot-sources every `.ps1` file in this folder. During import, it initializes `$script:m365SettingsReadbackContext` to `$null` without a separate initialization script. Keep these helpers private and out of the manifest exports.

Group closely related helpers in a script named for their shared domain. Keep unrelated helpers separate.

- `M365AdminCache.ps1` owns the module data lifetime and selective eviction. The broker supplies its own lifetime.
- `M365AdminCommandCatalog.ps1` defines catalog groups and assigns commands to them.
- `features/M365AdminCopilot.ps1` builds Purview AI baseline headers for `Get-M365AdminCopilotOverview` Security and `Get-M365AdminCopilotSetting` AIBaselineSummary, including when those views are reached through their bundles.
- `features/M365AdminEnhancedRestore.ps1` maps offboarding counts for the standalone Enhanced Restore getter and the Microsoft 365 Backup All view.
- `M365AdminOutput.ps1` shapes typed results and bundles, builds unavailable results, and selects the output format.
- `M365AdminSettings.ps1` loads [setting definitions](../data/AdminSettingDefinitions.psd1) once per module import, resolves aliases and tenant paths, prepares guarded full-document payloads, and validates and runs readback.
- `M365McpBridge.ps1` captures portal context and reads the domain list for the MCP worker.
- `M365PortalConnection.ps1` checks connection generation, tenant conflicts, and portal responses, updates connection settings and freshness, resolves tenant and shell identity, and copies web sessions.
- `M365PortalTransport.ps1` validates portal URIs, builds request headers, handles cached portal reads and Graph requests, shares Power Platform reads through `Invoke-M365PowerPlatformRead`, and extracts safe failure details.

Give each helper a unique top-level function name and its own comment-based help. Include a description, at least one example, and help for each parameter. Public commands in `../../functions` still use one matching file per command.

[Help.Tests.ps1](../../../tests/general/Help.Tests.ps1) uses the PowerShell AST to discover every top-level function regardless of filename. It requires comment-based help for each function and checks that its name resolves in the imported module.
