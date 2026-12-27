# M365Internals release signing

The manually dispatched **Sign M365Internals release candidate** workflow stages
the module from the exact dispatched commit on protected `main` in
`MSCloudInternals/M365Internals`. It signs the staged files on Windows with
SHA-256 and Microsoft's RFC 3161 timestamp service. The verification step
requires every staged PowerShell file to have a valid embedded Authenticode
signature, the configured full certificate subject and certificate profile EKU,
and a timestamp.
The signature policy covers `.ps1`, `.psm1`, `.psd1`, `.ps1xml`, `.cdxml`,
and `.xaml`. Documentation and license files travel with the module.
[PowerShell signing formats](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_signing?view=powershell-7.6)
and [Microsoft certificate and timestamp guidance](https://learn.microsoft.com/en-us/azure/artifact-signing/concept-certificate-management).

## Operator setup

1. Approve an existing Azure Artifact Signing account, regional endpoint, and
   active Public Trust certificate profile for M365Internals. Obtain the exact
   Windows certificate `Subject` from an independently trusted record of the
   approved publisher, along with the profile-specific Extended Key Usage
   (EKU) OID. Both values persist across leaf certificate renewal.
2. Configure the GitHub environment `artifact-signing` to allow only the
   branch `main`, with designated required reviewers and prevention of
   self-review. Disable bypass of the environment's protection rules. Set
   these nonsecret environment variables.

   | Variable | Value |
   | --- | --- |
   | `M365_SIGNING_CLIENT_ID` | Dedicated Entra application client ID |
   | `M365_SIGNING_TENANT_ID` | Entra tenant ID |
   | `M365_SIGNING_SUBSCRIPTION_ID` | Subscription containing the approved signing account |
   | `M365_SIGNING_ENDPOINT` | Approved account's regional HTTPS signing endpoint |
   | `M365_SIGNING_ACCOUNT` | Approved signing account name |
   | `M365_SIGNING_PROFILE` | Approved Public Trust certificate profile name |
   | `M365_SIGNING_PROFILE_EKU` | Approved certificate profile's unique EKU OID |
   | `M365_SIGNING_SUBJECT` | Full approved publisher certificate subject as returned by Windows |

3. Configure federation for the dedicated application's service principal.
   The repository currently uses GitHub's default name-based OIDC subject.

   | Claim | Value |
   | --- | --- |
   | Issuer | `https://token.actions.githubusercontent.com` |
   | Subject | `repo:MSCloudInternals/M365Internals:environment:artifact-signing` |
   | Audience | `api://AzureADTokenExchange` |

   Read back the repository's OIDC subject configuration before applying
   federation. The environment deployment branch policy restricts the ref
   because the subject identifies the environment. [Microsoft OIDC setup](https://github.com/Azure/artifact-signing-action/blob/main/docs/OIDC.md).
4. Grant the dedicated service principal **Artifact Signing Certificate Profile
   Signer** (`2837e146-70d7-4cfd-ad55-7efa6464f958`) on the approved profile
   resource only. The scope is
   `/subscriptions/<subscription-id>/resourceGroups/<resource-group>/providers/Microsoft.CodeSigning/codeSigningAccounts/<account>/certificateProfiles/<profile>`.
   Authentication uses the federated Azure CLI session.
   [Microsoft profile-level role assignment](https://learn.microsoft.com/en-us/azure/artifact-signing/tutorial-assign-roles).

## Pull request handoff check

Changes to release handoff files trigger a hosted check for branches in this
repository. It stages and uploads an unsigned test package, then calls the same
Windows download and clean-import workflow used by signed candidates. The test
artifact expires after one day. The check uses neither the signing environment
nor the publishing workflow.

## First signing control

After setup and explicit approval to create production signatures, dispatch
once from `main` and approve the environment deployment. There are no inputs.

```sh
gh workflow run sign-release.yml --repo MSCloudInternals/M365Internals --ref main
```

A successful run retains `M365Internals-signed-<commit>-<attempt>` as a
14-day Actions artifact. A separate Windows job without signing access downloads
the artifact and checks that it imports and builds its command catalog. Use only
candidates from successful workflow runs. Download and extract the candidate,
then use Windows PowerShell
7.6 or later to independently verify the extracted module against the approved
publisher subject.

```powershell
./build/Confirm-M365ReleaseSignature.ps1 -ModulePath ./M365Internals `
    -ExpectedSubject '<full approved subject>' -ExpectedProfileEku '<approved profile EKU OID>'
```

Gallery publication remains deferred. The existing build-autoupdate workflows
are separate manual entry points and are outside this signing procedure.
Track publication under
[issue #10](https://github.com/MSCloudInternals/M365Internals/issues/10).

## Prepublication checks

1. Stage the exact candidate with `build/Stage-M365Release.ps1` and repeat with
   `-VerifyOnly`. Check the version and release notes in the staged manifest.
2. In a disposable user profile, package the staged module into an isolated local
   PSResourceGet file repository. Install that exact version from the local feed.
   From outside the checkout, run `build/Test-M365ReleaseImport.ps1` against the
   installed module directory. Compare the exports and every staged file hash
   with the installed copy, including the metadata registry.
3. Repeat on supported runtimes. Record the commit, OS, PowerShell version,
   test results and signature verification separately. Local installation
   alone cannot verify Gallery availability or publisher identity.

On Linux with a custom `XDG_DATA_HOME`, the local feed rehearsal installed under
`~/.local/share/powershell/Modules` while PowerShell searched
`$XDG_DATA_HOME/powershell/Modules`. If import by name fails, check
`$env:PSModulePath` and the installed location. Import the trusted installed
manifest by full path, including its version directory, before reinstalling.

### Rehearse the package locally

Run this from a clean checkout in a disposable PowerShell 7.6 or later profile.
The staging command uses committed files and requires a new destination.

```powershell
$stage = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$commit = git rev-parse HEAD
./build/Stage-M365Release.ps1 -Commit $commit -Destination $stage
./build/Stage-M365Release.ps1 -Commit $commit -Destination $stage -VerifyOnly
./build/Test-M365LocalPackage.ps1 -ModulePath (Join-Path $stage 'M365Internals')
```

The rehearsal registers a temporary local file feed, packages the module there,
and saves the exact version to an isolated directory. A fresh process compares
the complete file inventory and hashes before import, then checks the exports,
full command catalog and help.
The script removes its feed and saved copy. The staged directory remains for inspection.
No Gallery key is needed. Use the signed artifact from protected main for release.
The older version-build script copies the source module alone and omits the
staged registry.
