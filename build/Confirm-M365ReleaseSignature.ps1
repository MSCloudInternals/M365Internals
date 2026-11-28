#Requires -Version 7.6
[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [string] $ModulePath,

    [Parameter(Mandatory)]
    [ValidateNotNullOrWhiteSpace()]
    [string] $ExpectedSubject
)

$ErrorActionPreference = 'Stop'
if (-not $IsWindows) {
    throw 'Authenticode verification requires Windows.'
}

foreach ($entryPoint in 'M365Internals.psd1', 'M365Internals.psm1') {
    if (-not (Test-Path -LiteralPath (Join-Path $ModulePath $entryPoint) -PathType Leaf)) {
        throw "Staged module is missing $entryPoint."
    }
}

$extensions = '.ps1', '.psm1', '.psd1', '.ps1xml', '.cdxml', '.xaml'
$files = @(Get-ChildItem -LiteralPath $ModulePath -File -Recurse -Force | Where-Object Extension -in $extensions)
foreach ($file in $files) {
    $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
    if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode') {
        throw "Expected a valid embedded Authenticode signature on $($file.FullName). Status: $($signature.Status)."
    }
    if ($signature.SignerCertificate.Subject -ine $ExpectedSubject) {
        throw "Unexpected Authenticode signer on $($file.FullName)."
    }
    if (-not $signature.TimeStamperCertificate) {
        throw "Missing Authenticode timestamp on $($file.FullName)."
    }
}
Write-Host "Verified $($files.Count) embedded Authenticode signatures with the expected signer and timestamp."
