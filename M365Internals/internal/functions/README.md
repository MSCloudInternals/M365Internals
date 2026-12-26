# Internal Functions

The module dot-sources every `.ps1` file in this folder. Keep these helpers private and out of the manifest exports.

Group closely related helpers in a script named for their shared domain. For example, `M365AdminOutput.ps1` handles result shaping and output selection, and `M365AdminCommandCatalog.ps1` defines catalog groups and assigns commands to them. Keep unrelated helpers separate.

Give each helper its own top-level function definition and comment-based help. Help tests discover those definitions through the PowerShell AST. Public commands in `../../functions` still use one matching file per command.
