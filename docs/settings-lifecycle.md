# Settings update lifecycle

These nine `Set-M365Admin*` commands update existing settings. The links lead to offline Pester fixtures. Paths and responses describe the implementation and mocks, without live service verification. Each setter has a pending-change `-WhatIf -PassThru` test. Preflight reads may run, but there is no write, tenant-wide cache invalidation, readback or output for a pending change.

## Seven full-object updates

Each setter gets a fresh baseline from the write path before confirmation. It copies the object and replaces or adds the supplied top-level keys. Omitted fields survive. Explicit false, zero and null are values. Supplying a nested object replaces that field. An empty settings map or invalid baseline stops processing. Equal values do not suppress a write.

| Setter and tests | Target and request | Example fields in the merged body |
| --- | --- | --- |
| [AgentFrontierAccess](../tests/functions/Set-M365AdminAgentFrontierAccess.Tests.ps1) | Agent Frontier access policy, POST `/admin/api/settings/company/frontier/access` | Set `FrontierPolicy` to 0 and retain `PolicyConfigurationId`. |
| [AppSetting](../tests/functions/Set-M365AdminAppSetting.Tests.ps1) | POST `/admin/api/settings/apps/{route}` for a validated name using the [path map](../M365Internals/internal/data/AdminSettingDefinitions.psd1) | OfficeScripts adds a field and changes `Enabled`. Store wraps a Boolean baseline as `{"Enabled":true}` before merging. UserOwnedAppsAndServices targets `userownedapps`. |
| [CompanySetting](../tests/functions/Set-M365AdminCompanySetting.Tests.ps1) | Under `/admin/api/Settings/company/`, PUT `theme/v2` for Theme or CustomThemes. POST `profile`, `helpdesk`, `tile`, `releasetrack` or `sendfromaddress` for the other names. | Theme changes `Enabled`. Profile also adds a field. |
| [CopilotPinPolicy](../tests/functions/Set-M365AdminCopilotPinPolicy.Tests.ps1) | Copilot pin policy, POST `/admin/api/settings/company/copilotpolicy/pin` | `CopilotPinningPolicy` can be 0. |
| [Microsoft365GroupSetting](../tests/functions/Set-M365AdminMicrosoft365GroupSetting.Tests.ps1) | GuestAccess posts to `/admin/api/settings/security/o365guestuser`. GuestUserPolicy posts to `/admin/api/Settings/security/guestUserPolicy`. | `AllowGuestAccess` can be false. |
| [PeopleSetting](../tests/functions/Set-M365AdminPeopleSetting.Tests.ps1) | PATCH `/fd/peopleadminservice/{tenant}/settings/namePronunciation` or `/fd/peopleadminservice/{tenant}/settings/pronouns` by name | `isEnabledInOrganization` is Boolean. |
| [SecuritySetting](../tests/functions/Set-M365AdminSecuritySetting.Tests.ps1) | PATCH `/admin/api/identitysecurity/securitydefaults` or either People path. POST the two Groups paths, `/admin/api/settings/security/{bingdatacollection,dataaccess}` or `/admin/api/Settings/security/{tenantLockbox,passwordpolicy,privacypolicy}`. | SecurityDefaults changes `isEnabled`. BingDataCollection changes `IsBingDataCollectionConsented`. |

The [shared tests](../tests/functions/Set-M365AdminWriteFailure.Tests.ps1) exercise one route per setter with a complete merged body and a thrown write failure. JSON object key order is immaterial. Array order, field presence and value types matter. The individual suites cover selected aliases and alternative methods.

- A successful write clears the tenant cache once and returns the non-null REST result by default, such as `{"Success":true}`. With `-PassThru`, the corresponding getter runs with `-Force` and the selected name where applicable. If the readback guard skips the request, the helper falls back to the write result.
- A thrown write failure terminates even with `-ErrorAction SilentlyContinue`. No cache clear or getter follows. Pin policy tests also exercise an unconfirmed transport failure and HTTP 302. App tests reject malformed or unavailable baselines before writing.

## [CopilotConnector](../tests/functions/Set-M365AdminCopilotConnector.Tests.ps1)

### Preflight and cache scope

The setter always calls `Get-M365AdminCopilotConnector -Name Connections -Raw -Force`. It resolves exactly one case-insensitive connection ID or one match across connection name and display name. Missing matches, ambiguous names and invalid or nonunique target IDs stop processing before the second read, `Get-M365AdminCopilotConnector -Name GallerySettings -Raw -Force`.

The setter retains `-Force` for compatibility. Omitting it or specifying `-Force:$false` still forces both reads. For each forced read, the [portal data helper](../M365Internals/internal/functions/M365PortalTransport.ps1) bypasses and clears that individual cache key and caches a successful result. These targeted refreshes can occur during preview and on an unchanged request. Only a successful POST triggers the setter's `Clear-M365Cache -TenantId`. The setter tests mock the getter and check its Force flags separately from tenant invalidation.

### Gallery edits and output

The setter expects one record with a string LogicalId matching `ALL` and a JSON string Payload containing an Entities array. It rejects malformed entities, multiple External entities, invalid source list shapes and invalid or duplicate exclusion IDs before writing. Missing External or an absent exclusion list means no exclusions.

Visibility depends on whether the selected ID occurs in External's ExcludedContentSources. If the state already matches, the setter leaves the gallery intact, including an empty External entity. It skips confirmation, POST and tenant invalidation and returns nothing by default. With `-PassThru` it returns the matching record from one additional `Get-M365AdminCopilotConnector -Name Connections -Force` call, even under `-WhatIf`. The projected getter can itself read GallerySettings.

Disabling appends `{"Id":"LSEGMCP01","Name":""}` for the example connector. Enabling removes only the selected exclusion. Removing the last exclusion drops External only when it has no content sources or extra fields. The JSON edit preserves unrelated values and array order.

A pending change prompts for the connector name and ID. POST to `/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings` with `LogicalId` set to `ALL`, `Path` set to `:` and `Payload` containing the updated gallery as a JSON string. After a successful write, clear the original tenant’s cache and return the REST result or the forced connector readback with `-PassThru`. If the original connection cannot be verified for both read paths, skip readback and return the confirmed write response, or nothing for an unchanged connector. A mocked HTTP 302 throws an unconfirmed-write error before tenant invalidation or readback. Forced reads bypass local cache but cannot prevent concurrent edits between preflight and POST.

## [UserOwnedAppSetting](../tests/functions/Set-M365AdminUserOwnedAppSetting.Tests.ps1)

Each supplied non-null toggle has its own confirmation. No baseline is fetched. Omitting all values throws. The order is fixed.

| Toggle | Request | Body |
| --- | --- | --- |
| LetUsersAccessOfficeStore | POST `/admin/api/settings/apps/store` | Only `Enabled`, a Boolean |
| LetUsersStartTrials | PUT `/admin/api/storesettings/iwpurchase/true` or `/admin/api/storesettings/iwpurchase/false` | None |
| LetUsersAutoClaimLicenses | POST `/fd/m365licensing/v1/policies/autoclaim` | Only `policyValue`, either `Enabled` or `Disabled` |

The setter pins the original tenant and connection generation across writes and grouped readback. Reconnecting stops further writes and prevents readback from a replacement connection. The setter discards individual responses. After one or more successes it clears the original tenant’s cache once. A completed update with `-PassThru` then returns the forced grouped getter result. A first-write failure propagates without clearing. Failure on write two or three reports the earlier success and the original error, clears once and skips remaining writes and readback. Earlier changes remain in place. Tests compare the ordered requests through the failed attempt under both Stop and SilentlyContinue.

### Recovering from a partial update

Catch the terminating error by checking `$_.FullyQualifiedErrorId -eq 'M365UserOwnedAppPartialUpdate'`. Its `TargetObject.CompletedSettings` is an ordered string array of parameter names whose writes returned successfully, including when only one succeeded. Omitted and declined settings are excluded. `TargetObject.StoppedAt` names the step where processing stopped. A connection change can prevent dispatch, and a lost response can leave persistence uncertain.

Verify the original account and tenant, then run `Get-M365AdminUserOwnedAppSetting -Force`. Compare StoreAccess, InAppPurchasesAllowed and AutoClaimPolicy with the requested state. Retry only outstanding changes. The setter does not retry or undo earlier writes.

## Maintainer validation of live writes

The [settings write validator](../build/live-validate-settings-write-cmdlets.ps1) stops before any reads, writes or artifact changes unless invoked directly with `-AllowLiveWrites`. Use it only in an authorized test tenant. It suppresses confirmation prompts. Even the 15 unchanged writes send real requests. Each requires an available, non-null baseline property and checks both the setter’s `-PassThru` result and a separate `-Force` read against that baseline. JSON object key order may vary. Array order, shape, string case and JSON types must match.

The other three checks temporarily reverse Bing data collection consent, name pronunciation and pronouns. Each requires a Boolean baseline and verifies the changed and restored values with forced reads. Once a change is attempted, the validator tries to restore the original value in `finally`, even if the setter throws. Any error or mismatch stops the run. If restoration fails or cannot be verified, check the tenant immediately and recover the original setting.

An opted-in run removes the previous `TestResults/Artifacts/settings-write-validation.json` before the first read and writes a new summary only after all 18 checks pass. The summary and new entries in the shared `live-admin-write-expansion-log.md` omit tenant values. The [offline tests](../tests/general/SettingsWriteValidation.Tests.ps1) use synthetic commands and temporary paths. They provide no evidence of live service behavior.

## Selector coverage and related live scripts

The [offline selector tests](../tests/functions/Set-M365AdminSelectorParity.Tests.ps1) cover 68 writable names including aliases across App, Company, Security, People and Microsoft 365 Group settings. They also verify that setters reject 27 getter-only names at parameter binding, including `CloudAppDiscoveryAggregatedAppsDetails` in Security.

These three build scripts also require `-AllowLiveWrites`. Use them only in an authorized test tenant.

- [Route discovery](../build/live-discover-settings-write-routes.ps1) replays full payloads as live writes and can overwrite concurrent edits. Protect the JSON output and shared log because payloads and response previews may expose tenant data.
- [Frontier and Copilot validation](../build/live-validate-agent-copilot-writes.ps1) accepts only integer `0` or `1`, toggles each policy and attempts restoration in `finally`. Restoration can fail and leave the policy changed. Check the tenant immediately if verification fails.
- [Copilot pin baseline restore](../build/restore-copilot-pin-policy-baseline.ps1) hardcodes the target to `1`. **It is not a general rollback.** Use it only when `1` is the intended policy.
