# Milestone 5 authentication qualification

Verified 30 December 2026 against public `main` at
`49b1ead7736552442e80acbe8d2414fb44b2cda9`. The checks were read-only: no
settings writes were attempted.

## Scope

- Cold browser sign-in on `paseo-director` using a fresh dedicated Chromium
  profile.
- Windows native device SSO on `paseo-windows` using the signed-in Windows
  account.
- Identity, a Current User read, a Company Profile read, and disconnect for
  each flow.

## Results

| Check | Cold browser sign-in | Windows native SSO |
| --- | --- | --- |
| Host | `paseo-director` | `paseo-windows` |
| Runtime | PowerShell 7.6.6, Chromium 156 | PowerShell 7.7.1 x64, Edge 159 |
| Start state | New dedicated profile; no shared cookies | Entra-joined device account |
| Sign-in | Browser flow with the browser-specific software passkey | Headless `-SSO` completed in 32.06 s |
| `Test-M365PortalIdentity` | Connected; account and tenant Verified | Connected; account and tenant Verified |
| Current User UPN | Matched the expected account | Matched the expected account |
| Company Profile | One object returned | One object returned |
| Disconnect | No active connection | No active connection |

The browser check used the approved Chromium virtual-authenticator helper to
load the browser-specific software passkey into the dedicated profile. It did
not reuse cookies from the shared browser session.

The Windows SSO run used the normal `Connect-M365Portal -SSO` path. No visible
window, credentials, or MFA interaction were needed.

## Verification shape

```powershell
Import-Module ./M365Internals/M365Internals.psd1

$connection = Connect-M365Portal -SSO -TimeoutSeconds 300
Test-M365PortalIdentity
Get-M365AdminUserSetting -Name CurrentUser -Force -Raw
Get-M365AdminCompanySetting -Name Profile -Force -Raw
Disconnect-M365Portal
```

The browser run used the same identity, read, and disconnect checks with
`Connect-M365Portal -Browser` and an explicit dedicated profile path.

## Residual finding

In both flows the portal `s.userid` cookie contained an opaque account
identifier rather than a UPN. `Connect-M365Portal` currently surfaces that
value as `Username` and `UserId`. The authenticated shell and the Current User
read remain authoritative for identity; callers should not parse `Username` as
an email in these flows. This is recorded in
[`KNOWN_ISSUES.md`](../../KNOWN_ISSUES.md#connection-and-bootstrap).

macOS native retained-profile SSO and cold browser sign-in were not re-run in
this qualification.
