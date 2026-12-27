# Microsoft Cloud Internals MCP

The local stdio server exposes a curated set of read-only M365 and Purview tools. Each provider uses its own PowerShell process and portal session. The client can request a connection using operator-supplied settings, then call the tool catalog. Tenant text in tool results is untrusted data.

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

## Tools

| Tool | Result |
| --- | --- |
| `m365_status`, `purview_status` | Local connection and identity verdicts. |
| `m365_connect`, `purview_connect` | Verified connection using local configuration. |
| `m365_disconnect`, `purview_disconnect` | Releases the local session. |
| `m365_current_user` | Admin portal principal ID, display name and UPN. |
| `m365_domains` | Domain names, up to 50. |
| `m365_directory_count` | Pass `{"resource":"users"}`, `{"resource":"devices"}` or `{"resource":"unlicensedUsers"}` to get `resource` and `count`. Graph totals for users and devices are eventually consistent. The unlicensed user total comes from the admin center. |
| `m365_enhanced_restore_status` | Pass `{}` to get `siteOffboardingCount`, `driveOffboardingCount` and `mailboxOffboardingCount`. Each unavailable subread returns `null`. A zero means the read succeeded with no offboarding units. |
| `purview_device_health` | The five standard device health counters. |
| `purview_audit_history` | Existing job metadata, up to 25 per page. |
| `purview_ediscovery_cases` | Case ID, name, status and type, up to 25. |

Both M365 count tools bypass the local cache. Directory counts support nonnegative JavaScript safe integers. Restore counts support nonnegative Int32 values or `null`.

Only for `unlicensedUsers`, an integer `-1` from the admin center means the total is unavailable. The tool returns the error `count_unavailable` without a total. A string `"-1"`, an integer `-1` for users or devices, other negative counts, missing fields, malformed counts and out-of-range values return `response_invalid`.

For audit history, provide an optional `limit` on the first call. If the result has a `nextCursor`, pass it alone as `cursor` on the next call. If a continued read returns `response_invalid`, retry the same cursor while the connection remains active. If it returns `cursor_expired`, start again without a cursor. Each cursor is local to one verified worker and expires after ten minutes. The service's continuation value remains in the worker.

## Verify

Run `npm test` for the offline stdio integration suite. Set `MSCI_PWSH` to the absolute path of the PowerShell executable you want to test. See the [maintainer validation handoff](../docs/milestone-1-validation.md) for the two-runtime commands.

Run `npm run test:live` with one or both providers explicitly configured for a lab. The auth flow can open a browser. The smoke test reports only counts and verdicts.

With M365 enabled, the smoke test verifies the account and tenant before reading the current principal, domains, all three `m365_directory_count` resources and `m365_enhanced_restore_status`. It records `unlicensedUsers` as `"unavailable"` on `count_unavailable` and continues with restore and the remaining checks. Each restore count retains its own value, including `null` for an unavailable read and `0` for a successful empty read. A failed restore call reports an error and sets a nonzero exit status. The smoke test rechecks the verified M365 session, disconnects and confirms the disconnected status.

For Purview, set `MSCI_LIVE_REQUIRE_AUDIT_CONTINUATION=1` in a lab with enough existing jobs to require distinct IDs across two pages.

## Lab qualification

Validation of `m365_directory_count` and `m365_enhanced_restore_status` is offline only, using synthetic portal responses over stdio.

The Linux stdio smoke run used M365 software-passkey authentication and the established Purview Edge profile. Both providers verified the account and tenant on the sessions used for their reads. M365 returned its current principal and three domains. Purview returned five device counters, two eDiscovery cases and two distinct audit job IDs across a live continuation. The smoke output recorded counts and verdicts only. Windows SSO and cold browser sign-in remain unqualified for the MCP.
