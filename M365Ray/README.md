# M365Ray

M365Ray is a DevTools extension for the Microsoft 365 admin portal that watches `admin.cloud.microsoft` traffic and maps recognized requests to `M365Internals` cmdlets.

## Features

- Captures `admin.cloud.microsoft` requests across the registry-backed tracked prefixes in `TrackedRequestPrefixes.json`.
- Keeps the latest 200 requests per panel in capture order and shows how many older requests were discarded. Save exports the retained requests. Clear resets the list and the discarded count.
- Maps recognized requests to the exported `M365Internals` cmdlets by using `CmdletApiMapping.json`.
- Falls back to `Invoke-M365AdminRestMethod` when no native cmdlet match is available.
- Reads request bodies from each finished DevTools network entry. If the body is unavailable, review the request before running the generated command. The panel never substitutes a body from another request to the same URL.
- Provides guarded access to the admin portal cookies required by `Connect-M365Portal`.

## Installation

1. Open your browser extensions page.
2. Enable developer mode.
3. Load the `M365Ray` folder as an unpacked extension.
4. Open `https://admin.cloud.microsoft` and then open DevTools.
5. Use the `M365Ray` panel to inspect captured requests and copy the generated PowerShell.

## Notes

- The generated PowerShell is best-effort and should be reviewed before you run it.
- Native cmdlet mappings intentionally prefer public `M365Internals` cmdlets over raw replay snippets.
- Edit the [portal surface registry](../build/metadata/portal-surface-registry.json) to change request matching. `CmdletMappingOverrides` is the historical name for the full list of mappings. The first matching entry wins. `TrackedPrefixes` controls capture.
- From the repository root, run `pwsh -NoProfile -File build/Sync-CmdletDocumentation.ps1` to regenerate `CmdletApiMapping.json` and `TrackedRequestPrefixes.json` for Chromium and Firefox. Sync overwrites manual edits to those files.
- Cookie copying is intended for local, temporary debugging only.
- The danger zone exposes sensitive admin portal cookies. Treat them like live credentials.
