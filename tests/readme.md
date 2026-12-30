# Testing M365Internals

Run from the repository root in a fresh PowerShell 7.6 or later process. The runner imports the local manifest afresh for each file and requires Pester 6.2.0. Use `InModuleScope M365Internals` or module-scoped mocks for private helpers. Use the same dependencies as [CI](../.github/workflows/validate.yml).

## PowerShell

```powershell
# Full offline run with durable summaries
./build/vsts-prerequisites.ps1
./build/run-maintainer-validation.ps1 -PassThru

# Run a single CI category
./build/vsts-validate.ps1 -Suite General
./build/vsts-validate.ps1 -Suite Function

# One file by filename pattern
./tests/pester.ps1 -Include 'SyncCmdletDocumentation*' -Output Detailed -PassThru

# Exercise the targeted regressions in temporary module copies
./tests/Invoke-MutationTests.ps1
```

The default maintainer run writes per-suite XML under `TestResults` and `maintainer-validation-summary.json` and `maintainer-validation-summary.md` under `TestResults/Artifacts`. JSON includes timings for every file. Markdown lists the ten slowest files. Keep generated results out of commits.

- `tests/general` checks the manifest, exports, help, architecture, documentation sync, discovery and release packaging. Signature verification requires Windows.
- `tests/functions` checks command behavior, including cache isolation, output shapes and write confirmation. Some transport tests use a local loopback listener.

An enabled unfiltered category must run at least one test. A filtered run may select only one category, but a filter that runs no tests fails. Inspect skipped cases separately. The default suite needs no tenant sign-in. Only supply `-LiveScript` for an explicitly approved lab run.

## Choosing coverage

Start with a sanitized observed payload, a documented contract, a regression or a specific risk. Explain why a synthetic failure matters, especially for writes, tenant isolation and recovery. Prefer JSON that passes through the normal parser for response shape tests. Exercise empty and singleton arrays where PowerShell can unwrap them.

Test shared behavior once. For a getter, assert its request and visible result. When testing freshness, vary the response between reads and use the real cache. Check dispatch counts where another request would change the outcome or cause a duplicate write. Avoid repeating every output mode for every malformed input.

For redaction tests, use synthetic inputs and descriptive case labels. Pester can include case data in NUnit names and print actual values on failure. Compare diagnostic text in memory and pass only a boolean to `Should` with a static `-Because` reason. Check that the expected diagnostic is present as well as checking what it omits.

## CI

Pull requests run General once and Function on both pinned PowerShell versions. The required `validate` job checks those results and the selected browser, MCP and Windows jobs. Changes under `.github`, `build` or `M365Internals` select all integrations. A missing comparison also runs all integrations.

Weekly and manual runs include every integration and the mutation checks. Each check runs its unmodified control first, changes one expression in a temporary module and requires a specific test assertion to fail. A surviving mutation, stale edit target or broken control fails the run. When refactoring, update the mutation site to represent the same defect.

## Browser panels and MCP

Use Node.js 20 or later. The browser tests compare shared assets byte for byte, run mapping behavior once, and exercise request handling in both browser environments. Install the pinned MCP dependencies before the installed smoke test, which uses the local npm cache.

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

Run `./build/Sync-CmdletDocumentation.ps1` and inspect `git diff`. The script updates both README inventories and the manifest exports. It generates both browsers’ JSON files from `CmdletMappingOverrides` and `TrackedPrefixes` in the [portal surface registry](../build/metadata/portal-surface-registry.json). Keep mappings in first-match order. Sync rejects unknown top-level mapping fields. When adding a field, update the registry validator, browser projection and round-trip test together. Both packages must match byte for byte, even after deleting the generated files and rerunning sync.
