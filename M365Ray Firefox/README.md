# M365Ray (Firefox)

A Firefox-compatible build of the M365Ray DevTools inspector for `admin.cloud.microsoft`.

## Install (Temporary)
1. Open `about:debugging` in Firefox.
2. Click `This Firefox`.
3. Click `Load Temporary Add-on...`.
4. Select `manifest.json` from the `M365Ray Firefox` folder.

Open DevTools and the `M365Ray` panel will be available.

## Notes
- `panel.js`, `panel.css`, and `devtools.js` sync from `M365Ray/` via `build/Sync-CmdletDocumentation.ps1`.
- Reads request bodies from each finished DevTools network entry. If the body is unavailable, review the request before running the generated command. The panel never substitutes a body from another request to the same URL.
- Uses Manifest v2 background scripts for compatibility.
- Captures `admin.cloud.microsoft` admin API, home bootstrap, and Graph proxy requests.
- Keeps the latest 200 requests per panel in capture order and shows how many older requests were discarded. Save exports the retained requests. Clear resets the list and the discarded count.
- Maps recognized requests to `M365Internals` cmdlets and falls back to `Invoke-M365AdminRestMethod` for unmatched calls.
- The danger zone exposes the admin portal cookies used by `Connect-M365Portal`.
