# Testing M365Internals

Run from the repository root in a fresh PowerShell 7.6 or later process. The runner imports the local module and requires Pester 6.2.0. Use the same dependencies as [CI](../.github/workflows/validate.yml).

## PowerShell

```powershell
# Full offline run with durable summaries
./build/run-maintainer-validation.ps1 -PassThru

# One file by filename pattern
./tests/pester.ps1 -Include 'SyncCmdletDocumentation*' -Output Detailed -PassThru
```

The default maintainer run writes per-suite XML under `TestResults` and `maintainer-validation-summary.json` and `maintainer-validation-summary.md` under `TestResults/Artifacts`. Keep generated results out of commits.

- `tests/general` checks the manifest, exports, help, architecture, documentation sync, discovery and release packaging. Signature verification requires Windows.
- `tests/functions` checks command behavior, including cache isolation, output shapes and write confirmation. Some transport tests use a local loopback listener.

An enabled unfiltered category must run at least one test. A filtered run may select only one category, but a filter that runs no tests fails. Inspect skipped cases separately. The default suite needs no tenant sign-in. Only supply `-LiveScript` for an explicitly approved lab run.

## Browser panels and MCP

Use Node.js 20 or later. Run the browser tests against both bundles. Install the pinned MCP dependencies before the installed smoke test, which uses the local npm cache.

```powershell
node --test tests/m365ray/*.test.cjs
Push-Location mcp
try {
    npm ci --ignore-scripts
    npm test
    npm run test:installed
} finally {
    Pop-Location
}
```

## Generated files

Run `./build/Sync-CmdletDocumentation.ps1` and inspect `git diff`. The script updates both README inventories and the manifest exports. It generates both browsers’ JSON files from `CmdletMappingOverrides` and `TrackedPrefixes` in the [portal surface registry](../build/metadata/portal-surface-registry.json). Keep mappings in first-match order. Both packages must match byte for byte, even after deleting the generated files and rerunning sync.
