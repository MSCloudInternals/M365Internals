# Internal Functions

The module dot-sources every `.ps1` file in this folder. Keep these helpers private and out of the manifest exports.

Group closely related helpers in a script named for their shared domain. Keep unrelated helpers separate.

- `M365AdminSettingsWrite.ps1` captures the write context, reads the baseline, merges the payload, and validates and runs readback.
- `M365AdminCache.ps1` copies cache values and gets, sets, and clears entries.
- `M365AdminOutput.ps1` handles result shaping and output selection.
- `M365AdminCommandCatalog.ps1` defines catalog groups and assigns commands to them.

Give each helper a unique top-level function name and its own comment-based help. Use the `M365Admin*.ps1` naming pattern for grouped files so help tests discover each definition through the PowerShell AST. Public commands in `../../functions` still use one matching file per command.
