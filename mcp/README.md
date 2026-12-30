# Microsoft Cloud Internals MCP

The local stdio server exposes a curated set of read-only M365 and Purview tools. Each provider uses its own PowerShell process and portal session. The client can request a connection using operator-supplied settings, then call the tool catalog. Tenant text in tool results is untrusted data.

## M365 domain compatibility

The minimum tagged M365Internals version for domain reads is 0.1.0. The 0.1.0, 0.1.1 and 0.2.0 tags contain the same private context and domain adapters. Prefer the matching checkout for the complete tool set. An explicit `MSCI_M365_MODULE` can still select a checkout predating the adapters. The worker retains that compatibility path until support for those checkouts is explicitly retired.

`npm run test:installed` exercises both adapter shapes with synthetic modules. It checks domain list shape and verifies that a session replacement during a device read withholds the result and disconnects the worker. This does not qualify every tool against historical packages.

## Run

Use Node.js 20 or later and PowerShell 7.6 or later. Run `npm ci` here. Configure your client to run Node with an absolute path to `server.mjs`. For example, supply a configuration like this through your MCP client.

```json
{
  "mcpServers": {
    "mscloudinternals": {
      "command": "node",
      "args": ["/absolute/path/to/M365Internals/mcp/server.mjs"],
      "env": {
        "MSCI_M365_AUTH": "passkey",
        "MSCI_M365_PASSKEY": "/private/path/to/admin.passkey",
        "MSCI_PURVIEW_MODULE": "/absolute/path/to/PurviewInternals/PurviewInternals/PurviewInternals.psd1",
        "MSCI_PURVIEW_PROFILE": "/private/path/to/purview-browser-profile"
      }
    }
  }
}
```

| Setting | Use |
| --- | --- |
| `MSCI_M365_AUTH` | `browser` by default, `passkey`, `sso`, or `off`. On Linux and macOS, SSO requires a signed-in dedicated Chromium profile. |
| `MSCI_M365_MODULE` | Optional absolute manifest path. Defaults to the module in the server checkout. |
| `MSCI_M365_PASSKEY` | Absolute local credential file path for passkey mode. Keep this file private. |
| `MSCI_M365_PROFILE`, `MSCI_M365_BROWSER` | Optional dedicated profile and browser for browser or SSO mode. |
| `MSCI_PURVIEW_MODULE` | Absolute manifest path. Supplying this enables the Purview tools. |
| `MSCI_PURVIEW_PROFILE`, `MSCI_PURVIEW_BROWSER` | Optional dedicated profile and browser for Purview sign-in. |
| `MSCI_M365_TENANT`, `MSCI_PURVIEW_TENANT` | Optional expected tenant GUID. Each provider checks it against its verified route. |
| `MSCI_PWSH` | PowerShell executable or absolute executable path. Defaults to `pwsh`. |

### First read

1. Call `m365_status` or `purview_status` to check the provider. Listing tools and checking status do not sign you in.
2. Call the corresponding `m365_connect` or `purview_connect`. Check that the returned status is connected and both identity verdicts are `Verified`.
3. Try `m365_domains` with `{"limit": 1}`, or `purview_device_health` with `{}`. If the result is `not_connected`, connect the same provider and retry.

A failed reconnect preserves the old worker. Successful reconnect, disconnect and interrupted worker operations discard the affected worker's local state. Keep the two browser profiles separate if using browser sign-in for both.

### Connection timeouts

The worker passes a 60-second sign-in wait to M365 browser and SSO and to Purview browser sign-in. M365 passkey sign-in uses the outer MCP deadline. The server allows 150 seconds for the full connection, including worker startup, module import, sign-in and identity verification. On that deadline it returns `timeout` and closes the candidate worker.

Configure the MCP client or host to allow at least 165 seconds for each connect tool call so the server can return its result. The bundled SDK clients use `{ timeout: 165_000 }` as the third argument to `callTool`. The SDK's default 60-second request timeout can cancel the call while the server is still connecting.

## Tools

| Tool | Result |
| --- | --- |
| `m365_status`, `purview_status` | Local connection and identity verdicts. |
| `m365_connect`, `purview_connect` | Verified connection using local configuration. |
| `m365_disconnect`, `purview_disconnect` | Releases the local session. |
| `m365_current_user` | Admin portal principal ID, display name and UPN. |
| `m365_domains` | Domain names, up to 50. An empty array returns no items. Each row must provide a usable string in `Name`, `DomainName` or `id`, checked in that order. An unusable row returns `response_invalid`, even beyond the requested limit. |
| `m365_directory_count` | Pass `{"resource":"users"}`, `{"resource":"devices"}` or `{"resource":"unlicensedUsers"}` to get `resource` and `count`. Graph totals for users and devices are eventually consistent. The unlicensed user total comes from the admin center. |
| `m365_directory_sync_status` | Pass only `{}` to get five Booleans named `isDirSyncEnabled`, `isSyncNormal`, `isPasswordSyncEnabled`, `isPasswordSyncNormal` and `isDirSyncObjectErrors`. |
| `m365_tenant_flag` | Pass exactly one field, `name`, as in `{"name":"reportsPrivacyEnabled"}`. Allowed names are `reportsPrivacyEnabled`, `unifiedStorageQuotaEligible` and `hasObjectsWithDirSyncErrors` (case-sensitive). The result contains only the requested `name` and a Boolean `value`. |
| `m365_enhanced_restore_status` | Pass `{}` to get `siteOffboardingCount`, `driveOffboardingCount` and `mailboxOffboardingCount`. Each unavailable subread returns `null`. A zero means the read succeeded with no offboarding units. |
| `m365_service_health` | Pass `{}` to get `statusText` (nonblank, up to 500 characters) and `serviceCount` (length of the `ServiceStatus` array). The read uses no page limit and omits incident details. |
| `m365_message_center_summary` | Pass `{}` to get only `unreadMessageCount`, the portal's unread total. |
| `m365_backup_service_status` | Pass `{}` to get `status` (nonblank, up to 100 characters) and `disableReason` (up to 200 characters or `null`) from `serviceStatus`. The result excludes identities. |
| `purview_device_health` | The five standard device health counters. |
| `purview_audit_history` | Existing job metadata, up to 25 per page. |
| `purview_ediscovery_cases` | Case ID, name, status and type, up to 25. |

Directory counts, directory sync status, tenant flags, restore, service health, Message Center and backup status reads bypass the local cache. Directory, service and unread message counts must be nonnegative JavaScript safe integers. Message Center accepts an Int32 or Int64 unread total from the portal. Restore counts support nonnegative Int32 values or `null`.

Directory sync status requires a verified M365 session. The worker calls `Get-M365AdminTenantSetting -Name DirectorySyncManagement -Force -Raw` once and lowercases only the initial `I` of each flag name. It preserves `false` and omits machine and account names, support links and all other details. Missing or incorrectly cased flags and non-Boolean values, including arrays, return `response_invalid`.

Each tenant flag read requires a verified M365 session and calls `Get-M365AdminTenantSetting` with `-Force -Raw` for one setting. The reports privacy and directory sync error settings return Booleans directly. For `unifiedStorageQuotaEligible`, the worker reads only `isEligible` from `UnifiedStorageQuotaEligibility` and omits the over-quota status. A result such as `{"name":"unifiedStorageQuotaEligible","value":false}` is a successful read. Missing or non-Boolean values, arrays and mismatched response names return `response_invalid`.

Message Center may ignore `-Top 1` and send the full message payload to the PowerShell worker. The worker passes only the unread count to the MCP client and excludes all message records and bodies.

The backup read checks `RawData.serviceStatus` on the typed backup result. Service health, Message Center and backup require all fields listed above. Service health `statusText` and backup `status` and `disableReason` accept Unicode text but reject control characters (category `Cc`). The required `disableReason` field may be empty or `null`. Control characters, missing fields, malformed response objects, invalid types and out-of-range values return `response_invalid`.

Only for `unlicensedUsers`, an integer `-1` from the admin center means the total is unavailable. The tool returns the error `count_unavailable` without a total. A string `"-1"`, an integer `-1` for users or devices, other negative counts, missing fields, malformed counts and out-of-range values return `response_invalid`.

For audit history, provide an optional `limit` on the first call. If the result has a `nextCursor`, pass it alone as `cursor` on the next call. If a continued read returns `response_invalid`, retry the same cursor while the connection remains active. If it returns `cursor_expired`, start again without a cursor. Each cursor is local to one verified worker and expires after ten minutes. The service's continuation value remains in the worker.

## Verify

Run `npm test` for the offline stdio integration suite. Set `MSCI_PWSH` to the absolute path of the PowerShell executable you want to test. See the [maintainer validation handoff](../docs/milestone-1-validation.md) for the two-runtime commands.

Run `npm run test:installed` after `npm ci` to check all 12 M365 tool names and exercise an isolated checkout with a synthetic portal. The test reinstalls production dependencies from the local npm cache.

Run `npm run test:live` with one or both providers explicitly configured for a lab. The auth flow can open a browser. The smoke test reports only counts and verdicts.

With M365 enabled, the smoke test verifies the account and tenant before reading the current principal, domains and all three `m365_directory_count` resources. It records `unlicensedUsers` as `"unavailable"` on `count_unavailable` and continues.

For directory sync, the test checks the exact five keys and their Boolean types. It reports only a `directorySyncStatusCheck` verdict and never prints the flags. Each `m365_enhanced_restore_status` count retains its own value, including `null` for an unavailable read and `0` for a successful empty read.

The test calls `m365_tenant_flag` once per allowed name and checks for exactly the echoed name and a Boolean value. It records only `"passed"` or `"failed"` for each name in `tenantFlagChecks` and never prints flag values.

The test also validates service health, Message Center and backup service status. It reports only `serviceCount`, `unreadMessageCount` and a `backupServiceStatusCheck` verdict for these reads. It never prints status text or disable reasons. A failed sync, tenant flag, restore or summary check reports the phase and a fixed error code, sets a nonzero exit status and lets the remaining checks run. The test rechecks the verified M365 session, disconnects and confirms the disconnected status.

For Purview, set `MSCI_LIVE_REQUIRE_AUDIT_CONTINUATION=1` in a lab with enough existing jobs to require distinct IDs across two pages.

## Lab qualification

On 2026-12-29, the Linux M365 stdio smoke test verified the account and tenant using software-passkey sign-in. It checked the current principal, domains, directory counts, directory sync, tenant flags, restore, service health, Message Center and backup status, then confirmed disconnect. The test accepts unavailable counts as documented above. This run covered M365 only.

An earlier Linux stdio smoke run used M365 software-passkey authentication and the established Purview Edge profile. Both providers verified the account and tenant on the sessions used for their reads. M365 returned its current principal and three domains. Purview returned five device counters, two eDiscovery cases and two distinct audit job IDs across a live continuation. The smoke output recorded counts and verdicts only. Windows SSO and cold browser sign-in remain unqualified for the MCP.

### Timing a live smoke run

Set `MSCI_LIVE_TIMINGS=1` before running `npm run test:live` to log each phase and its elapsed milliseconds to standard error. The timing records include no response data. A completed call can still return a tool error. Use the error records and exit status to evaluate the run. A lost identity ends access to the session. Start a new verified connection before another run.
