![](./images/m365internals-banner.jpg "M365Internals")

# M365Internals

Welcome to M365Internals, the unofficial PowerShell module to interact with the Microsoft 365 admin center. The module provides direct access to the same portal-backed APIs used by `admin.cloud.microsoft`, so you can script and automate tenant, settings, search, Viva, reporting, navigation, and related admin-center data.

Start with [installation](#installation) and [your first read](#first-read), or see the [MCP client setup](mcp/README.md) for stdio clients.

## Description

M365Internals is a PowerShell module that provides direct access to Microsoft 365 admin center portal APIs. It enables automation and scripting capabilities for managing and querying Microsoft 365 admin resources including tenant configuration, company settings, domains, groups, recommendations, reporting, search, security settings, and related portal metadata.

## Disclaimer

This is an unofficial, community-driven project and is not affiliated with, endorsed by, or supported by Microsoft. This module interacts with undocumented APIs that may change without notice.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

USE AT YOUR OWN RISK. The authors and contributors are not responsible for any issues, data loss, or security implications that may arise from using this module.

## Key Features

### Caching Functionality

Many cmdlets in this module implement intelligent caching to improve performance and reduce repeated portal calls:

- Cached data is stored in memory with tenant-aware cache keys
- Data is cached for 15 minutes by default, including HomeData (previously five minutes).
- Many read cmdlets support the `-Force` parameter to bypass cache and retrieve fresh data
- The next read after expiry fetches fresh data

Example:
```powershell
# First call retrieves from the admin center and caches the result
Get-M365AdminShellInfo

# Second call uses cached data if it is still valid
Get-M365AdminShellInfo

# Force a fresh retrieval
Get-M365AdminShellInfo -Force
```

Use `Set-M365DataCachePolicy` without a connection to change the lifetime for this module instance. Choose an integer from 1 to 1440 minutes or use zero to disable data caching. Longer lifetimes can return older data. Changing the value clears cached data across all tenants, including ShellInfo. Broker and sign-in lifetimes are independent. The setting survives reconnects and resets when you unload the module.

Preview the change below. Omit `-WhatIf` to apply it.

```powershell
Set-M365DataCachePolicy -Minutes 30 -WhatIf
Set-M365DataCachePolicy -Minutes 0 -WhatIf
Set-M365DataCachePolicy -Reset -WhatIf
```

### Result Shapes

Most cmdlets are designed to be useful interactively first, while still exposing the underlying portal-backed data.

- Page and feature-family cmdlets often return grouped objects that mirror the major sections or tabs of the admin center.
- Smaller cmdlets often return a direct payload or a small composite of related payloads.
- When a tenant-specific section is unavailable, the cmdlet should return a structured informational object instead of failing the whole command when possible.

In practice, this means `-Name All` is intended to help you explore an area quickly, while narrower `-Name` values let you retrieve one section at a time.

### Standardized Unavailable Results

When a tenant-specific, optional, or informational sub-surface does not return usable data, many cmdlets now return a standardized object instead of failing the full command.

- These objects use the `M365Admin.UnavailableResult` type name.
- Common fields include `Name`, `Status`, `Reason`, `Description`, and `Error`.
- This makes it easier to script against partial results without parsing exception text.

Example:
```powershell
$result = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration

$result.UserSyncAppOutboundDetails | Format-List Name, Status, Reason, Description
```

### Friendly Output And Raw Output

When it makes sense, the module prefers a more user-friendly default output instead of returning the portal payload exactly as-is.

- Friendly output is easier to scan and script against for common admin tasks.
- Raw output is better when you need to inspect the original admin-center response shape.

Several cmdlets now support both `-Raw` and `-RawJson` and return a friendlier summarized or page-oriented object by default:

```powershell
# Friendly summarized output
Get-M365AdminBookingsSetting

# Original admin-center payload
Get-M365AdminBookingsSetting -Raw

# Original admin-center payload as formatted JSON
Get-M365AdminBookingsSetting -RawJson

# Page-oriented default output
Get-M365AdminCopilotSetting

# Underlying leaf payload bundle
Get-M365AdminCopilotSetting -Raw

# Page-oriented default output
Get-M365AdminSearchAndIntelligenceSetting

# Underlying leaf payload bundle
Get-M365AdminSearchAndIntelligenceSetting -Raw

# Raw company settings payload as formatted JSON
Get-M365AdminCompanySetting -Name Profile -RawJson
```

This same `friendly by default, raw on demand` pattern now applies broadly across the Settings-family getters, including app, company, security, people, search, report, tenant, user, Viva, Microsoft Edge, Microsoft 365 Backup, and related Org settings cmdlets.

### Validation Status

The current publish-readiness pass included authenticated live validation against `admin.cloud.microsoft` by using a software passkey-backed session.

- The public cmdlet surface was exercised in five live validation batches.
- Validation confirmed the current request shapes for mixed GET and POST cmdlets such as `Get-M365AdminUserSetting`.
- Software passkey-backed validation is currently more reliable than saved-cookie reuse for broad live testing.
- Maintainers can now run `./build/run-maintainer-validation.ps1` for the standard Pester pass and optionally append one or more live scripts with `-LiveScript`.
- The JSON and Markdown summaries under `TestResults/Artifacts` record the running PowerShell version and the Pester version loaded by the runner, including on failed runs. If Pester is skipped or fails to load, the JSON version is `null` and Markdown reports `Skipped` or `Unknown`.

Known tenant-specific or optional sections should still be expected to return structured informational results instead of hard failures when the live portal behaves the same way.

### Maintainer surface discovery workflow

The repo now keeps the browser-capture and discovery inventory in `build/metadata/portal-surface-registry.json` instead of scattering that knowledge only across ad hoc scripts and extension mappings.

- The registry records normalized request templates without tenant-specific values, discovery-only surfaces, top-level portal routes, route interaction recipes, write-probe candidates, and the header profiles needed for browser-backed captures.
- Edit `CmdletMappingOverrides` and `TrackedPrefixes` in the registry, then run `pwsh -NoProfile -File build/Sync-CmdletDocumentation.ps1` to regenerate both browsers’ JSON files. The historical key `CmdletMappingOverrides` holds the complete mapping list in first-match order. Coverage reads this same list directly.
- `build/export-settings-surface-captures.ps1` now generates its Playwright browser plan from the registry.
- `build/run-edge-agent-copilot-browser-capture.ps1` generates the Agent/Copilot browser plan from the same registry.
- `build/run-edge-portal-surface-discovery.ps1` now applies route-specific interaction recipes, records normalized snapshots, and writes a diff against the previous discovery run so maintainers can spot newly introduced portal features or changed request shapes.
- `build/Compare-M365AdminSpecCoverage.ps1` compares nodoc operations with exported command implementations, aliases, references and proposed writes. See the [coverage review and new read examples](docs/nodoc-coverage.md).
- `build/live-discover-settings-write-routes.ps1` and `build/live-discover-remaining-agent-copilot-routes.ps1` now consume registry-backed write probe plans instead of carrying their own hardcoded candidate lists.

Recommended maintainer setup:

1. Run the standard Pester pass with `./build/run-maintainer-validation.ps1` before connecting. Pester reloads the module and clears its connection.
2. Prefer a maintainer workstation with Microsoft Edge available and an account that can open the target admin-center surfaces.
3. Connect to the admin portal in the PowerShell session that will run the capture script.
4. Run one or more browser-backed discovery scripts such as:
   - `./build/run-edge-settings-browser-capture.ps1`
   - `./build/run-edge-agent-copilot-browser-capture.ps1`
   - `./build/run-edge-portal-surface-discovery.ps1`
5. When you have an updated nodoc spec bundle, run `./build/Compare-M365AdminSpecCoverage.ps1 -SpecRoot <path-to-specification>` to generate a coverage report before deciding which routes need live validation or repo changes.
6. Review `TestResults/Artifacts/portal-surface-discovery-diff.json` and the timestamped files under `TestResults/Artifacts/portal-surface-discovery-history/` before deciding whether a registry update is needed. The default baseline is scoped to the tenant, capture plans, and tracked prefixes.
7. When you want an agent to do the enrichment loop for you, use this prompt:
   - `Run build/run-edge-portal-surface-discovery.ps1, inspect the diff/history artifacts, update build/metadata/portal-surface-registry.json to cover any newly observed surfaces or interactions, regenerate derived artifacts with build/Sync-CmdletDocumentation.ps1, and rerun tests/pester.ps1.`

Moving this workflow into CI is still possible later, but it should be treated as a self-hosted-runner path rather than a GitHub-hosted workflow target. The main operational gaps are still:

- browser-capable authenticated admin sign-in without exposing reusable session material on shared infrastructure
- a safe way to provision and rotate tenant-scoped discovery credentials
- stable Microsoft Edge and Playwright runtime availability on the runner
- storage-state export, artifact retention, and review of unexpected-request diffs
- guardrails for any future route probes that move beyond read-only discovery

The self-hosted discovery workflow is proposed. For now, run the capture scripts manually, review the resulting diff, and update `build/metadata/portal-surface-registry.json` only after confirming the observed requests.

### Confirmed Write Coverage

The module now exposes write-capable cmdlets for the Settings-family routes that accepted live no-op payload replays from the authenticated admin-center session.

- `Set-M365AdminAppSetting` continues to cover the app settings routes that already supported reversible write validation.
- `Set-M365AdminUserOwnedAppSetting` continues to cover Office Store access, trials, and auto-claim licensing policy.
- `Set-M365AdminCompanySetting` now covers Help Desk, Profile, Release Track, Send From Address, Theme, and Tile payloads.
- `Set-M365AdminSecuritySetting` now covers Bing data collection, data access, guest policy, guest access, password policy, privacy policy, tenant lockbox, security defaults, and the People-backed name-pronunciation and pronouns security surfaces.
- `Set-M365AdminPeopleSetting` now covers the direct People toggles for name pronunciation and pronouns.
- `Set-M365AdminMicrosoft365GroupSetting` now covers the Microsoft 365 Groups guest access and guest user policy payloads.

For higher-impact Settings routes, live validation used no-op roundtrips with the current payload to confirm the method and body contract without changing tenant state. Lower-risk toggles such as Bing data collection, name pronunciation, and pronouns were also exercised with reversible live mutations.

## Available Cmdlets

### Authentication

Use Connect-M365Portal for sign-in and session reuse. Connect-M365PortalBy* commands forward existing scripts to the same flows.

| Cmdlet | Description |
| --- | --- |
| Connect-M365Portal | Connect to the Microsoft 365 admin center by using cookies, existing sessions, or built-in auth flows |
| Connect-M365PortalByBrowser | Compatibility wrapper for `Connect-M365Portal -Browser` |
| Connect-M365PortalByCredential | Compatibility wrapper for `Connect-M365Portal -Credential` or `-PromptForCredential` |
| Connect-M365PortalByEstsCookie | Compatibility wrapper for `Connect-M365Portal -EstsCookie` |
| Connect-M365PortalByPhoneSignIn | Compatibility wrapper for `Connect-M365Portal -PhoneSignIn` |
| Connect-M365PortalBySoftwarePasskey | Compatibility wrapper for `Connect-M365Portal -Passkey -KeyFilePath` |
| Connect-M365PortalBySSO | Compatibility wrapper for `Connect-M365Portal -SSO` |
| Connect-M365PortalByTemporaryAccessPass | Compatibility wrapper for `Connect-M365Portal -TAP` |
| Disconnect-M365Portal | Releases the local Microsoft 365 portal connection. |

### Agents & Copilot

Agent inventory, policy, tool, and Copilot management surfaces.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminAgent | Retrieve the Agents > All agents route-family payloads |
| Get-M365AdminAgentFrontierAccess | Retrieve the Agents Frontier access policy payload |
| Get-M365AdminAgentOverview | Retrieve Agents overview inventory, adoption, and risky-agent payloads |
| Get-M365AdminAgentSetting | Retrieve Agents settings, sharing, templates, and user-access payloads |
| Get-M365AdminAgentTool | Retrieve Agents tools payloads such as the MCP server inventory |
| Get-M365AdminCopilotBillingUsage | Retrieve Copilot Billing & usage tab payloads and billing policy data |
| Get-M365AdminCopilotConnector | Retrieve Copilot Connectors gallery and connection inventory payloads |
| Get-M365AdminCopilotCreditCost | Estimates the cost of a quantity of Copilot AI credits. |
| Get-M365AdminCopilotOverview | Retrieve Copilot Overview, Security, Usage, and About payloads |
| Get-M365AdminCopilotPinPolicy | Retrieve the Copilot pin policy payload |
| Get-M365AdminCopilotPrompt | Retrieves the organization's published Copilot prompts. |
| Get-M365AdminCopilotPromptReport | Retrieves usage analytics for published Copilot prompts. |
| Get-M365AdminCopilotSetting | Retrieve Copilot settings payloads, including the explicit CodeAutoApprove policy selector |
| Test-M365AdminCopilotPromptImport | Checks a local organizational Copilot prompt import CSV. |

### Billing and licenses

Billing and licensing reads from the Microsoft 365 admin center.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminNeptuneConfigurationPlan | Retrieves Neptune licensing configuration plans. |
| Get-M365AdminNeptuneCreditRequest | Retrieves Neptune licensing credit requests. |

### Org Settings & Workloads

Org settings, workload settings, and workload-specific configuration cmdlets.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminAppEnvironmentGroup | Retrieves environment groups used for Microsoft 365 app governance. |
| Get-M365AdminAppSetting | Retrieve app settings including Bookings, Briefing, Microsoft 365 Groups and Office Online |
| Get-M365AdminBookingsSetting | Retrieve the Bookings org settings flyout with friendly property names |
| Get-M365AdminBrandCenterSetting | Retrieve Brand center configuration and BrandGuide site URL data |
| Get-M365AdminCompanySetting | Retrieve company settings such as profile, help desk, release track, and theme |
| Get-M365AdminContentUnderstandingSetting | Retrieve Content Understanding settings and related admin payloads |
| Get-M365AdminIntegratedAppSetting | Retrieve the Settings > Integrated apps landing-page payloads |
| Get-M365AdminManagedApp | Retrieves Microsoft 365 managed apps from Power Platform inventory. |
| Get-M365AdminMicrosoft365BackupSetting | Retrieve the Settings > Microsoft 365 Backup landing-page payloads |
| Get-M365AdminMicrosoft365GroupSetting | Retrieve Microsoft 365 Groups guest access and ownerless group policy data |
| Get-M365AdminMicrosoft365InstallationOption | Retrieve Microsoft 365 installation options and release-management data |
| Get-M365AdminMicrosoftEdgeSetting | Retrieve the Settings > Microsoft Edge landing-page payloads |
| Get-M365AdminPayAsYouGoService | Retrieve pay-as-you-go billing, backup, and Content Understanding payloads |
| Get-M365AdminPeopleSetting | Retrieve People settings such as profile card properties, name pronunciation, and pronouns |
| Get-M365AdminSecuritySetting | Retrieve security settings such as MFA, guest access, and security defaults |
| Get-M365AdminSelfServicePurchaseSetting | Retrieve self-service trials and purchases product policy data |
| Get-M365AdminService | Retrieve service configuration such as Modern Auth, Planner, and Viva data |
| Get-M365AdminUserOwnedAppSetting | Retrieve user-owned apps and services settings such as store access, in-app purchases, and auto-claim policy |
| Get-M365AdminVivaSetting | Retrieve Viva module, role, and Glint client lookup settings |

### Search, Reports & Insights

Search, reporting, recommendations, and insights-focused read surfaces.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminEnhancedRestoreStatus | Retrieve Enhanced Restore status by using the admin center Graph proxy |
| Get-M365AdminRecommendation | Retrieve recommendations, alerts, and suggestions from the admin center |
| Get-M365AdminReportSetting | Retrieve reporting settings, dashboard preferences, overview metrics and inactive usage |
| Get-M365AdminSearchAndIntelligenceSetting | Retrieve the Settings > Search & intelligence landing-page sections |
| Get-M365AdminSearchSetting | Retrieve search configuration, result types, QnA, news, and connector data |

### Tenant, Users & Relationships

Tenant, user, group, domain, partner, and relationship management surfaces.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminDomain | Retrieve domain summaries, inventory, records, DNS health and dependencies |
| Get-M365AdminGroup | Retrieve group lists, labels, and group permission payloads |
| Get-M365AdminIntuneDevice | Retrieves the Intune device list from the Microsoft 365 admin center. |
| Get-M365AdminPartnerClient | Retrieve delegated partner client data for DAP and GDAP scenarios |
| Get-M365AdminPartnerRelationship | Retrieve the Settings > Partner relationships payloads |
| Get-M365AdminTenantRelationship | Retrieve multi-tenant organization and user sync relationship data |
| Get-M365AdminTenantSetting | Retrieve tenant settings such as account SKUs, data location, and privacy state |
| Get-M365AdminUserSetting | Retrieve current-user, role, product, dashboard-layout, and token-broker admin data |

### Platform & Utilities

Navigation, shell, feature, bootstrap, and supporting platform metadata.

| Cmdlet | Description |
| --- | --- |
| Get-M365AdminBillingSetting | Retrieves a billing, licensing, or marketplace view from the Microsoft 365 admin center. |
| Get-M365AdminCommandCatalog | Lists M365Internals commands, valid -Name choices and preview support offline. |
| Get-M365AdminDirectorySyncError | Retrieve directory sync error rows from the admin center settings surface |
| Get-M365AdminEdgeSiteList | Retrieve Microsoft Edge enterprise site lists and notifications |
| Get-M365AdminFeature | Retrieve admin center feature metadata, including the explicit Agent365Config selector |
| Get-M365AdminHealth | Retrieve a Message Center or Service Health view |
| Get-M365AdminHomeData | Retrieve the home page ClassicModernAdminDataStream payload |
| Get-M365AdminNavigation | Retrieve primary or asynchronous navigation payloads from the admin center |
| Get-M365AdminNotification | Retrieves the current user's Microsoft 365 admin notifications. |
| Get-M365AdminShellInfo | Retrieve coordinated bootstrap shell information from the admin center |
| Get-M365AdminSupportSetting | Retrieves one Microsoft 365 admin center support setting. |
| Get-M365PortalConnectionStatus | Reports local Microsoft 365 portal connection availability. |
| Get-M365PowerPlatformEnvironment | Lists Power Platform environments available to the authenticated user. |
| Get-M365PowerPlatformRuleBasedPolicy | Reads Power Platform governance policies and environment-group policy assignments. |
| Set-M365DataCachePolicy | Sets the in-memory data cache lifetime for this module instance. |
| Test-M365PortalIdentity | Checks the identity of the active Microsoft 365 admin portal session. |

### Write Operations

State-changing cmdlets that post, put, or patch admin-center settings.

| Cmdlet | Description |
| --- | --- |
| Set-M365AdminAgentFrontierAccess | Update the Agents Frontier access policy by merging provided values into the current payload |
| Set-M365AdminAppSetting | Update an app settings payload by merging provided values into the current admin-center payload |
| Set-M365AdminCompanySetting | Update supported company settings payloads such as Help Desk, Profile, Release Track, Theme, and Tile |
| Set-M365AdminCopilotConnector | Updates the Copilot connector visibility state for users. |
| Set-M365AdminCopilotPinPolicy | Update the Copilot pin policy by merging provided values into the current payload |
| Set-M365AdminMicrosoft365GroupSetting | Update Microsoft 365 Groups guest access and guest user policy payloads |
| Set-M365AdminPeopleSetting | Update the People name-pronunciation and pronouns payloads |
| Set-M365AdminSecuritySetting | Update supported security settings payloads such as Bing data collection, guest access, privacy policy, and security defaults |
| Set-M365AdminUserOwnedAppSetting | Update Office Store access, trials, and auto-claim settings for user-owned apps and services |

### Advanced Access

Low-level REST access helpers for authenticated admin-center requests.

| Cmdlet | Description |
| --- | --- |
| Invoke-M365AdminRestMethod | Invoke authenticated REST requests against `admin.cloud.microsoft` |

## Installation

Use PowerShell 7.6 or later (`pwsh`) on Windows, Linux, or macOS. Install the signed module from the [PowerShell Gallery](https://www.powershellgallery.com/packages/M365Internals).

```powershell
Install-PSResource -Name M365Internals -Repository PSGallery -Scope CurrentUser
Import-Module M365Internals
```

### From GitHub

The source checkout is unsigned. Only import from a clone you trust. Leave your execution policy unchanged.

To use the module in the current session, clone the repository and import the manifest directly.

```powershell
git clone https://github.com/MSCloudInternals/M365Internals.git
Set-Location ./M365Internals
Import-Module ./M365Internals/M365Internals.psd1
```

### Optional current-user installation

From the clone root, run this once to copy only `M365Internals/` into your user Modules folder on `$env:PSModulePath`. PowerShell uses `Documents\PowerShell\Modules` on Windows and defaults to `~/.local/share/powershell/Modules` on Linux and macOS.

```powershell
& {
    $modules = if ($IsWindows) {
        Join-Path (Split-Path -LiteralPath $PROFILE.CurrentUserAllHosts) 'Modules'
    } else {
        [System.Management.Automation.Platform]::SelectProductNameForDirectory('USER_MODULES')
    }
    if (($env:PSModulePath -split [IO.Path]::PathSeparator) -cnotcontains $modules) {
        throw "$modules is missing from PSModulePath."
    }
    if (-not (Test-Path -LiteralPath ./M365Internals/M365Internals.psd1 -PathType Leaf)) {
        throw 'Run this from the clone root.'
    }
    $destination = Join-Path $modules 'M365Internals'
    # Without -Force, New-Item refuses an existing directory.
    $null = New-Item -ItemType Directory -Path $destination -ErrorAction Stop
    Copy-Item -Path ./M365Internals/* -Destination $destination -Recurse -ErrorAction Stop
}
```

The snippet refuses to overwrite an existing directory. If copying fails, inspect the partial directory before retrying. After a successful install, run `Import-Module M365Internals` from any directory in a new `pwsh` session.

See the [roadmap](docs/roadmap.md) and the [maintainer validation handoff](docs/milestone-1-validation.md).

## MCP server

The [local MCP server](mcp/README.md) exposes verified, read-only M365 and Purview tools over stdio.

## Usage

### First read

After importing the module, compare the company settings commands offline. **Names** counts the declared `-Name` choices. Inspect `NameValues` for the full list, including `All` where supported. The getter and setter can accept different choices. An empty array means the command declares no fixed set for `-Name`.

```powershell
$catalog = Get-M365AdminCommandCatalog -CmdletName '*CompanySetting'
$catalog
($catalog | Where-Object Kind -eq Get).NameValues
$preview = $catalog | Where-Object { $_.SupportsWhatIf -and $_.NameValues -contains 'Profile' }
$preview.NameValues
Get-Help -Name $preview.Cmdlet -Examples
```

The **Raw** column indicates support for both `-Raw` and `-RawJson`. **Force** and **WhatIf** show which commands accept those switches. Use `-CmdletName` for wildcard searches. You can also pipe literal names or `Get-Command` results to the catalog.

Connect with your authorized admin account, then verify the active account and tenant before reading data. For an expected-identity check, supply the account object ID in the resource tenant and the resource tenant ID from a trusted source.

```powershell
$null = Connect-M365Portal -ErrorAction Stop
$identity = Test-M365PortalIdentity -ExpectedPrincipalId $expectedPrincipalId -ExpectedTenantId $expectedTenantId
if (-not $identity.Connected -or $identity.AccountVerification -ne 'Verified' -or
    $identity.ResourceTenantVerification -ne 'Verified') {
    throw 'Reconnect with the intended account and tenant before reading portal data.'
}
$companyProfile = Get-M365AdminCompanySetting -Name Profile -ErrorAction Stop
```

A valid selector does not guarantee data. An optional or tenant-specific section can return an `M365Admin.UnavailableResult`. Inspect its reason before proceeding. For an available profile, this example previews a change to the company name. The setter reads a fresh copy of the profile and shows the proposed operation without submitting it.

```powershell
if ($companyProfile.PSTypeNames -contains 'M365Admin.UnavailableResult') {
    $companyProfile | Select-Object Name, Status, Reason, Description
} elseif ($companyProfile.ItemName -eq 'Profile') {
    $companyProfile | Select-Object ItemName, Name
    Set-M365AdminCompanySetting -Name Profile -Settings @{ Name = 'Contoso' } -WhatIf
}
```

If you only want to check whether this PowerShell session has a connection, run
`Get-M365PortalConnectionStatus`. That check does not contact the portal.

When you finish, use `Disconnect-M365Portal` in builds that include it.
This clears the module's local connection and cached reads across tenants.
Browser profiles and caller-supplied sessions remain intact. You can safely
disconnect twice. To check availability in your installed version, run
`Get-Command Disconnect-M365Portal -ErrorAction SilentlyContinue`.

### Authentication notes

- `Connect-M365Portal` opens a browser by default. Use `-Browser` to select it explicitly. The `-BrowserSignIn` alias and the `Connect-M365PortalBy*` wrappers remain available for existing scripts.
- `-Passkey -KeyFilePath` supports local and Azure Key Vault-backed software passkeys. `-SoftwarePasskey` is an alias. A key file alone still selects this flow. `-KeyVaultTenantId` scopes vault access only.
- Use `-Credential` with a PSCredential, `-Username` with a secure `-Password`, or `-PromptForCredential`. All three support `-TimeoutSeconds`, `-MfaMethod` and optional `-TotpSecret`.
- `-Browser` and `-SSO` use dedicated Chromium profiles. Use `-PrivateSession` for a temporary profile.
- `-ResetWebSession` revalidates an independent copy of the active session. Missing or conflicting tenant evidence leaves the original connection in place. Reset cannot be combined with `-SkipValidation`.
- Use `Test-M365PortalIdentity` with trusted expected principal and resource tenant IDs after connecting or resetting. Require both verdicts to be `Verified` before using the session. A sign-in hint such as `-TenantId` alone cannot verify identity.
- `Get-M365PortalConnectionStatus` reports whether this PowerShell session has a portal connection and whether its retained browser profile directory is available. It uses local state and makes no portal requests.
- Browser sign-in resolves an explicit `-ProfilePath` to an absolute filesystem directory before launch. Repeat the same browser and profile to reuse its sign-in state.
- Reconnect validation uses a separate candidate web session and routing headers. The stored connection stays active until the candidate succeeds.
- `Test-M365PortalIdentity` corroborates the current-user principal and active tenant against the authenticated admin shell on the same session. It returns only verdicts. Missing evidence returns `Unknown`. The software-passkey flow was qualified on the Linux lab. Windows native SSO and cold browser sign-in were qualified live on 30 December 2026; see [Milestone 5 authentication qualification](docs/milestone-5/README.md).
- `-SSO` supports native device sign-in on Windows and dedicated Chromium profile reuse on Linux and macOS. Headless sign-in depends on the browser completing sign-in without user interaction.
- `-Browser` and `-SSO` wait for the admin portal session until the configured timeout. They leave Entra account selection and MFA in the browser. If headless sign-in times out, retry with `Connect-M365Portal -SSO -Visible` using the same browser, profile and tenant. Verify the result with `Test-M365PortalIdentity`.
- The portal can reject stale cookies. `-EstsCookie` (alias `-ESTS`) accepts plain or secure input through the pipeline. The named cookie parameters also work without the switch.

For a local passkey with a positive signature counter in the credential or Chromium sidecar, PowerShell reserves the next value in `<key file>.browser-counter` before signing. It keeps that reservation even if sign-in fails, and leaves the credential JSON as it was. Keep the sidecar next to the key. PowerShell uses a persistent lock file beside it and fails if another PowerShell attempt holds the lock. Run the Chromium helper and PowerShell sequentially against the same key and sidecar because Chromium does not take that lock. Counterless local passkeys still send zero, and Key Vault-backed passkeys use their existing counter behavior.

Keep the key, sidecar, and lock as ordinary files in an owner-controlled directory. PowerShell rejects symbolic links and reparse points on the key-file leaf, sidecar, and lock. Unix lock files require owner-only permissions. The link checks run separately from the filesystem operations. Keep the directory protected from other writers that could swap entries or create hard links.

### Authentication examples

Choose one method. Keep credentials, key files and cookies private.

```powershell
# Interactive browser (default) or a private browser session
Connect-M365Portal
Connect-M365Portal -Browser -PrivateSession

# Local or Azure Key Vault-backed software passkey
Connect-M365Portal -Passkey -KeyFilePath '.\admin.passkey'
Connect-M365Portal -Passkey -KeyFilePath '.\admin-kv.passkey' -KeyVaultTenantId $vaultTenantId

# Prompt for credentials or supply a PSCredential
Connect-M365Portal -PromptForCredential -MfaMethod PhoneAppNotification
Connect-M365Portal -Credential $credential

# Temporary Access Pass or Microsoft Authenticator phone sign-in
$tap = Read-Host 'Temporary Access Pass' -AsSecureString
Connect-M365Portal -Username 'admin@contoso.com' -TAP $tap
Connect-M365Portal -PhoneSignIn -Username 'admin@contoso.com'

# Browser-based SSO on Windows
Connect-M365Portal -SSO -Visible

# Existing ESTS cookie, portal cookies or web session
$secureCookie | Connect-M365Portal -EstsCookie
Connect-M365Portal -EstsCookie -EstsAuthCookieValue $estsCookie
Connect-M365Portal -RootAuthToken $root -SPAAuthCookie $spa -OIDCAuthCookie $oidc
Connect-M365Portal -WebSession $session

# Revalidate a copy of the current session
Connect-M365Portal -ResetWebSession
```

### Choose the output you need

After verifying the tenant, use a named view to limit the read. The default view includes context, `-Raw` returns the provider data for a pipeline, and `-RawJson` takes precedence if both switches are supplied.

```powershell
Get-M365AdminCompanySetting -Name Profile
Get-M365AdminCompanySetting -Name Profile -Raw | Get-Member
Get-M365AdminCompanySetting -Name Profile -RawJson
```

For Groups, pass the page token back unchanged. The service decides how many rows to return.

```powershell
$page = Get-M365AdminGroup -Name Groups -Raw
if ($page.PageToken) {
    $next = Get-M365AdminGroup -Name Groups -PageToken $page.PageToken -Raw
}
```

Directory sync errors support local filtering. Use a string field and value present in your results. Filtering runs before paging and does not reduce the upstream request.

```powershell
Get-M365AdminDirectorySyncError -Filter @{ DisplayName = 'Example User' } -First 25
```

### Examples

```powershell
# Retrieve admin center shell information
Get-M365AdminShellInfo

# Retrieve the asynchronous navigation payload
Get-M365AdminNavigation -Async

# Retrieve the full feature payload
Get-M365AdminFeature -All

# Retrieve the Agent 365 feature configuration
Get-M365AdminFeature -Name Agent365Config

# Retrieve the company profile settings payload
Get-M365AdminCompanySetting -Name Profile

# Retrieve the Copilot overview payloads
Get-M365AdminCopilotOverview

# Retrieve the Copilot connectors payloads
Get-M365AdminCopilotConnector

# Retrieve the raw Copilot connectors payload bundle
Get-M365AdminCopilotConnector -Raw

# Retrieve the Copilot Billing & usage payloads
Get-M365AdminCopilotBillingUsage

# Retrieve the raw Copilot Billing & usage payload bundle
Get-M365AdminCopilotBillingUsage -Raw

# Retrieve the Copilot settings payloads
Get-M365AdminCopilotSetting

# Retrieve the Copilot Code automatic-approval policy
Get-M365AdminCopilotSetting -Name CodeAutoApprove

# Retrieve the current Copilot pin policy
Get-M365AdminCopilotPinPolicy

# Retrieve the current Agents Frontier access policy
Get-M365AdminAgentFrontierAccess

# Retrieve the raw Copilot settings payload bundle
Get-M365AdminCopilotSetting -Raw

# Retrieve the Agents overview payloads
Get-M365AdminAgentOverview

# Retrieve the All agents payloads
Get-M365AdminAgent

# Read the first page of the native All agents Registry
Get-M365AdminAgent -Name RegistryInventory

# Retrieve the at-most-one exceptions sample and aggregate count metadata from the Overview query
Get-M365AdminAgent -Name ExceptionsPreview

# Read one source at a time from the Frontier Local agents inventory
Get-M365AdminAgent -Name LocalDefenderRuntimeProtectionAgents
Get-M365AdminAgent -Name LocalVsCodeAgents
Get-M365AdminAgent -Name LocalAppControlAgents

# Retrieve the Agents tools payloads
Get-M365AdminAgentTool

# Retrieve the Agents settings payloads
Get-M365AdminAgentSetting

# Retrieve the raw Agents settings payload bundle
Get-M365AdminAgentSetting -Raw

# Retrieve the summarized Bookings org settings
Get-M365AdminBookingsSetting

# Retrieve the raw Bookings org settings payload
Get-M365AdminBookingsSetting -Raw

# Retrieve People settings org data
Get-M365AdminPeopleSetting

# Retrieve the canonical service view; legacy aliases such as MicrosoftToDo still resolve here
Get-M365AdminService -Name Todo

# Inspect the modeled interactive-only Account Linking surface metadata
Get-M365AdminSearchSetting -Name AccountLinking

# Inspect the modeled telemetry request metadata
Get-M365AdminPayAsYouGoService -Name Telemetry

# Retrieve an admin-center brokered token for Azure Resource Manager
Get-M365AdminUserSetting -Name TokenWithExpiry -TokenAudience 'https://management.azure.com/'

# Retrieve grouped tenant relationship data and inspect any tenant-specific unavailable sections
Get-M365AdminTenantRelationship -Name MultiTenantCollaboration

# Retrieve domain dependencies for a specific domain
Get-M365AdminDomain -Dependencies -DomainName 'contoso.com' -DependencyKind 1

# Retrieve Microsoft 365 Groups org settings
Get-M365AdminMicrosoft365GroupSetting

# Retrieve Microsoft 365 installation options
Get-M365AdminMicrosoft365InstallationOption

# Retrieve Project settings
Get-M365AdminAppSetting -Name Project

# Retrieve grouped user-owned apps and services settings
Get-M365AdminUserOwnedAppSetting

# Retrieve pay-as-you-go service settings
Get-M365AdminPayAsYouGoService

# Retrieve the Search & intelligence landing-page sections
Get-M365AdminSearchAndIntelligenceSetting

# Retrieve the raw Search & intelligence payload bundle
Get-M365AdminSearchAndIntelligenceSetting -Raw

# Retrieve the Integrated apps landing-page payloads
Get-M365AdminIntegratedAppSetting

# Retrieve the Microsoft 365 Backup landing-page payloads
Get-M365AdminMicrosoft365BackupSetting

# Retrieve the directory sync errors list
Get-M365AdminDirectorySyncError

# Retrieve the Partner relationships landing-page payloads
Get-M365AdminPartnerRelationship

# Retrieve the Microsoft Edge landing-page payloads
Get-M365AdminMicrosoftEdgeSetting

# Retrieve fresh shell information without using cache
Get-M365AdminShellInfo -Force

# Invoke a direct authenticated request to the admin center
Invoke-M365AdminRestMethod -Path '/admin/api/coordinatedbootstrap/shellinfo'
```

## Preview settings changes

See the [settings examples in the module guide](M365Internals/README.md#preview-settings-changes).
Each example uses `-WhatIf` to preview the change. The commands can read the
current tenant configuration during a preview.

## License

See LICENSE file for details.
