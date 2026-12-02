# Description

This is the folder, where all the tests go.

Those are subdivided in two categories:

 - General
 - Function

## General Tests

General tests are function generic and test for general policies.

These test scan answer questions such as:

 - Is my module following my style guides?
 - Does any of my scripts have a syntax error?
 - Do my scripts use commands I do not want them to use?
 - Do my commands follow best practices?
 - Do my commands have proper help?

Basically, these allow a general module health check.

These tests are already provided as part of the template.

## Function Tests

A healthy module should provide unit and integration tests for the commands & components it ships.
Only then can be guaranteed, that they will actually perform as promised.

However, as each such test must be specific to the function it tests, there cannot be much in the way of templates.

## Maintainer Validation Workflow

### Standard Validation From a Fresh Checkout

Use PowerShell 7.6 or later. Hosted validation exercises PowerShell 7.6.6
and 7.7.0. From the repository root, run the checked-in prerequisite script
and maintainer runner:

```powershell
pwsh -NoLogo -NoProfile -File ./build/vsts-prerequisites.ps1
pwsh -NoLogo -NoProfile -File ./build/run-maintainer-validation.ps1
```

The prerequisite script installs missing dependencies, including Pester 6.2.0
and PSScriptAnalyzer. The maintainer runner calls `./tests/pester.ps1` to run
the general and function suites without tenant access. Pester writes XML
results under `TestResults/`. The runner writes JSON and Markdown summaries
under `TestResults/Artifacts/`, including the PowerShell and loaded Pester
versions.

### Optional Authenticated Validation

The maintainer runner accepts optional scripts via `-LiveScript`. It resolves
relative script paths from `build/` and runs the scripts after the standard
suite succeeds. See the [README's maintainer surface discovery workflow](../README.md#maintainer-surface-discovery-workflow)
for checked-in discovery helpers and their requirements. Set up the authorized
portal session in the same PowerShell process as the helper. Review structured
`M365Admin.UnavailableResult` objects in the context of the tenant, since some
endpoints are tenant-conditional.

### Historical Five-Batch Validation

On 2026-03-24, maintainers exercised the public cmdlet surface in five
authenticated admin-center batches using a software passkey-backed session.
All five batches passed again after the publish-readiness cleanup. The
standard Pester run at that time reported 6,344 tests with zero failures.
The cleanup removed `Set-Location` from the menu comparison helper and
addressed analyzer findings in portal bootstrap and passkey helpers,
including silent catches, naming, and output metadata.

The sweep used local, untracked assets under `TestResults/` and `TestScripts/`.
These included `TestResults/live-cmdlet-batch.ps1`, the earlier monolithic
`TestResults/live-cmdlet-smoke.ps1`, and
`TestScripts/Validate-AdminMenuCmdlets.ps1` for menu comparison. Batch runs
wrote `TestResults/BatchX-results.jsonl` by default. A fresh checkout contains
the standard runner and tests described above. The historical harnesses and
their results were local to the validation workspace.
