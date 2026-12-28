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
   branch `main`. Require the maintainer as the sole reviewer, allow
   self-approval and disable administrator bypass. Verify these settings before
   granting signing access. Configure the following nonsecret environment variables.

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

The existing build-autoupdate workflows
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

## Publish the verified package

Use the same package for the GitHub release and the Gallery. Keep the original
signed workflow archive and its digest. Package the verified signed stage, install
from a local feed and compare the installed files against the stage. Preserve
the exact `.nupkg` and its SHA-256. Do not package the checkout directly.

1. Configure the repository variables `GALLERY_SIGNER_SUBJECT` and
   `GALLERY_PROFILE_EKU` from the approved signing profile. The verification
   job uses these public certificate details without signing access.
2. Restrict the separate `powershell-gallery` environment to the `main` branch,
   with the maintainer as sole reviewer, self-approval allowed and administrator
   bypass disabled. Store a short-lived [Gallery API key](https://learn.microsoft.com/powershell/gallery/how-to/managing-profile/creating-apikeys)
   as the environment secret `PSGALLERY_API_KEY`. Scope it to `M365Internals` only.
   Choose new-package permission for the first release and a version-publishing
   permission for updates. Never put a key in dispatch inputs or a release asset.
3. Draft a GitHub release tagged `v<version>` targeting the exact signed commit.
   Attach `M365Internals.<version>.nupkg` and include its SHA-256 in the notes.
   Check the target and assets before publishing. Immutable releases lock the
   tag and files. The automatic GitHub source archives lack the signatures.
4. Run **Publish M365Internals to PowerShell Gallery** from protected `main`
   with the stable version (for example `0.1.0`) and **publish unchecked**.
   This checks the published immutable asset, attestation, digest, identity,
   signatures and timestamps without accessing the Gallery key.
5. For a real publication, run again with **publish checked**. Compare the
   verification summary with the retained digest before approving the
   `powershell-gallery` deployment. The new job downloads the same asset and
   checks the digest again before sending it to PSGallery.
6. Verify the version on the [Gallery](https://www.powershellgallery.com/packages/M365Internals)
   and install from PSGallery in a clean profile. Verify the publisher and
   installed files again. If publishing times out, check the listing and version
   before retrying. Revoke the one-time key and remove the environment secret.
