# M365Internals

Use PowerShell 7.6 or later to inspect Microsoft 365 tenant settings, licensing, service health and reports. You can also [preview settings changes](#preview-settings-changes) before applying them.

## Description

M365Internals connects to the Microsoft 365 admin center at `admin.cloud.microsoft`. Available data and settings depend on your tenant, licenses and permissions. Start with [installation](#installation), then [explore the commands offline](#explore-the-commands-offline).

## Disclaimer

This is an unofficial, community-driven project and is not affiliated with, endorsed by, or supported by Microsoft. This module interacts with undocumented APIs that may change without notice.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

USE AT YOUR OWN RISK. The authors and contributors are not responsible for any issues, data loss, or security implications that may arise from using this module.

## Key Features

### Module Layout

The module follows the same high-level structure as XDRInternals, adapted for Microsoft 365 admin-center APIs:

- `functions/` contains exported cmdlets such as `Connect-M365Portal`, the `Connect-M365PortalBy*` compatibility wrappers, the `Get-M365Admin*` family, and `Invoke-M365AdminRestMethod`
- `internal/functions/` contains helper functions for cache management, session state, portal request handling, Graph proxy access, and software-passkey authentication
- `M365Internals.psd1` is the module manifest
- `M365Internals.psm1` loads the module content from the folder structure above
- `M365Internals.Format.ps1xml` contains custom formatting definitions for module output types

### Caching Functionality

The module includes shared in-memory caching for portal metadata and repeated read operations:

- Cached responses are stored in memory with tenant-aware cache keys.
- Many read cmdlets support `-Force` when you need to bypass cache and fetch a fresh payload.
- Data is cached for 15 minutes by default, including HomeData (previously five minutes).

Example:
```powershell
# Retrieve and cache shell information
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

### Friendly Output And Raw Output

The module favors interactive, page-oriented outputs where that better matches the admin center.

- Many `-Name All` experiences return grouped objects that mirror major portal sections.
- Many Settings-family cmdlets support `-Raw` to return the underlying payload and `-RawJson` to emit that payload as formatted JSON.
- Tenant-specific, optional, or informational sub-results increasingly use the `M365Admin.UnavailableResult` type instead of throwing or returning ad hoc placeholder objects.

This keeps broad exploratory commands useful even when one part of a page is unavailable in the current tenant while still preserving easy access to the original admin-center response shape.

### Validation Notes

Current validation work has confirmed the public cmdlet surface live by using software passkey-backed sessions against `admin.cloud.microsoft`.

- Passkey-backed sessions are the most reliable validation path so far.
- Cookie-based reuse remains best-effort and can still fail during admin portal bootstrap or handoff.
- Mixed GET and POST surfaces, including `Get-M365AdminUserSetting`, were validated against live request shapes.

### Authentication Notes

- `Connect-M365Portal` opens a browser by default. Use `-Browser` to select it explicitly. The `-BrowserSignIn` alias and the `Connect-M365PortalBy*` wrappers remain available for existing scripts.
- `-Passkey -KeyFilePath` supports local and Azure Key Vault-backed software passkeys. `-SoftwarePasskey` is an alias. A key file alone still selects this flow. `-KeyVaultTenantId` scopes vault access only.
- Use `-Credential` with a PSCredential, `-Username` with a secure `-Password`, or `-PromptForCredential`. All three support `-TimeoutSeconds`, `-MfaMethod` and optional `-TotpSecret`.
- `-Browser` and `-SSO` use dedicated Chromium profiles. Use `-PrivateSession` for a temporary profile.
- `-ResetWebSession` revalidates an independent copy of the active session. Missing or conflicting tenant evidence leaves the original connection in place. Reset cannot be combined with `-SkipValidation`.
- Use `Test-M365PortalIdentity` with trusted expected principal and resource tenant IDs after connecting or resetting. Require both verdicts to be `Verified` before using the session. A sign-in hint such as `-TenantId` alone cannot verify identity.
- `Get-M365PortalConnectionStatus` reports whether this PowerShell session has a portal connection and whether its retained browser profile directory is available. It uses local state and makes no portal requests.
- `-SSO` supports native device sign-in on Windows and dedicated Chromium profile reuse on Linux and macOS. Headless sign-in depends on the browser completing sign-in without user interaction.
- `-Browser` and `-SSO` wait for the admin portal session until the configured timeout. They leave Entra account selection and MFA in the browser. If headless sign-in times out, retry with `Connect-M365Portal -SSO -Visible` using the same browser, profile and tenant. Verify the result with `Test-M365PortalIdentity`.
- The portal can reject stale cookies. `-EstsCookie` (alias `-ESTS`) accepts plain or secure input through the pipeline. The named cookie parameters also work without the switch.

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
| Get-M365AdminNeptuneConfigurationPlan | Retrieve the Neptune licensing configuration-plan collection |
| Get-M365AdminNeptuneCreditRequest | Retrieve Neptune licensing credit requests with optional service, state, count and limit filters |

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

### From the PowerShell Gallery

Install the signed [M365Internals package](https://www.powershellgallery.com/packages/M365Internals) for your account from PowerShell 7.6 or later.

```powershell
Install-PSResource -Name M365Internals -Repository PSGallery -Scope CurrentUser
Import-Module M365Internals -ErrorAction Stop
Get-Module M365Internals | Select-Object Name, Version, Path
```

### From GitHub

The source checkout is unsigned. From the root of a trusted clone, import the manifest directly.

```powershell
Import-Module ./M365Internals/M365Internals.psd1 -ErrorAction Stop
```

## Usage

### Explore the commands offline

You can browse the catalog and inspect examples before signing in.

```powershell
Get-M365AdminCommandCatalog -Group TenantUsersAndRelationships
(Get-M365AdminCommandCatalog -CmdletName Get-M365AdminCompanySetting).NameValues
Get-Command Set-M365AdminCompanySetting | Get-M365AdminCommandCatalog
Get-Help Set-M365AdminCompanySetting -Examples
```

For a verified tenant read, unavailable results and a `-WhatIf` preview, follow the [first read example](https://github.com/MSCloudInternals/M365Internals#first-read).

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

### Examples

```powershell
# Retrieve the Agent 365 feature configuration
Get-M365AdminFeature -Name Agent365Config

# Retrieve company profile settings
Get-M365AdminCompanySetting -Name Profile

# Retrieve the Copilot overview payloads
Get-M365AdminCopilotOverview

# Retrieve the Copilot connectors payloads
Get-M365AdminCopilotConnector

# Retrieve the Copilot Billing & usage payloads
Get-M365AdminCopilotBillingUsage

# Retrieve the Copilot settings payloads
Get-M365AdminCopilotSetting

# Retrieve the Copilot Code automatic-approval policy
Get-M365AdminCopilotSetting -Name CodeAutoApprove

# Retrieve the Agents overview payloads
Get-M365AdminAgentOverview

# Retrieve the All agents payloads
Get-M365AdminAgent

# Retrieve the Agents Frontier access policy payload
Get-M365AdminAgentFrontierAccess

# Retrieve the Agents tools payloads
Get-M365AdminAgentTool

# Retrieve the Agents settings payloads
Get-M365AdminAgentSetting

# Retrieve the Copilot pin policy payload
Get-M365AdminCopilotPinPolicy

# Retrieve the raw Agents settings payload bundle
Get-M365AdminAgentSetting -Raw

# Retrieve the summarized Bookings org settings
Get-M365AdminBookingsSetting

# Retrieve an admin-center brokered token for Azure Resource Manager
Get-M365AdminUserSetting -Name TokenWithExpiry -TokenAudience 'https://management.azure.com/'

# Retrieve grouped tenant relationship data
Get-M365AdminTenantRelationship -Name MultiTenantCollaboration

# Retrieve domain dependencies for a specific domain
Get-M365AdminDomain -Dependencies -DomainName 'contoso.com' -DependencyKind 1

# Retrieve People settings org data
Get-M365AdminPeopleSetting

# Retrieve Microsoft 365 Groups org settings
Get-M365AdminMicrosoft365GroupSetting

# Retrieve Microsoft 365 installation options
Get-M365AdminMicrosoft365InstallationOption

# Retrieve Project settings
Get-M365AdminAppSetting -Name Project

# Retrieve the canonical service view; legacy aliases such as MicrosoftToDo still resolve here
Get-M365AdminService -Name Todo

# Inspect the modeled interactive-only Account Linking surface metadata
Get-M365AdminSearchSetting -Name AccountLinking

# Inspect the modeled telemetry request metadata
Get-M365AdminPayAsYouGoService -Name Telemetry

# Retrieve grouped user-owned apps and services settings
Get-M365AdminUserOwnedAppSetting

# Retrieve pay-as-you-go service settings
Get-M365AdminPayAsYouGoService

# Retrieve the Search & intelligence landing-page sections
Get-M365AdminSearchAndIntelligenceSetting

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

# Invoke an authenticated admin-center request directly
Invoke-M365AdminRestMethod -Path '/admin/api/coordinatedbootstrap/shellinfo'
```

## Preview settings changes

Verify the account and tenant with `Test-M365PortalIdentity` first. These
examples use `-WhatIf`. They can read the current configuration but do
not save changes. To apply an intended change, review the values, replace
`-WhatIf` with `-Confirm` and add `-PassThru` for the refreshed result.

When changing several user-owned app settings, each update is separate. If a later update fails, check which earlier changes took effect before retrying.

```powershell
# Preview changes to the company Help Desk payload
Set-M365AdminCompanySetting -Name HelpDesk -Settings @{ CustomSupportEnabled = $true } -WhatIf

# Preview changes to only one company profile field
Set-M365AdminCompanySetting -Name Profile -Settings @{ Name = 'Contoso' } -WhatIf

# Preview changes to the Copilot pin policy
Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 1 } -WhatIf

# Preview changes to the Agents Frontier access policy
Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = 1 } -WhatIf

# Preview changes to Bing data collection consent
Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $false } -WhatIf

# Preview changes to the People pronouns toggle
Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ isEnabledInOrganization = $true } -WhatIf

# Preview changes to the Microsoft 365 Groups guest user policy payload
Set-M365AdminMicrosoft365GroupSetting -Name GuestUserPolicy -Settings @{ AllowGuestInvitations = $false } -WhatIf

# Preview changes to Project settings
Set-M365AdminAppSetting -Name Project -Settings @{ IsRoadmapEnabled = $false } -WhatIf

# Preview disabling a Copilot connector by its connection name
Set-M365AdminCopilotConnector -ConnectionName 'Google Contacts' -Enabled $false -WhatIf

# Preview disabling trials
Set-M365AdminUserOwnedAppSetting -LetUsersStartTrials $false -WhatIf
```

## License

See the LICENSE file for more details.
