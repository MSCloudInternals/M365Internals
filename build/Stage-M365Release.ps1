#Requires -Version 7.6
[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-f]{40}$')]
    [string] $Commit,

    [Parameter(Mandatory)]
    [string] $Destination,

    [switch] $VerifyOnly
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repository = Split-Path -Parent $PSScriptRoot
$Destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
$metadataSource = 'build/metadata/portal-surface-registry.json'
$metadataTarget = 'M365Internals/metadata/portal-surface-registry.json'
$metadataPath = Join-Path $Destination $metadataTarget

if ((git -C $repository rev-parse HEAD) -cne $Commit) {
    throw 'Checkout differs from the release commit.'
}

if (-not $VerifyOnly) {
    $archive = Join-Path ([IO.Path]::GetTempPath()) ("m365-" + [guid]::NewGuid() + ".zip")
    $null = New-Item -Path $Destination -ItemType Directory
    try {
        git -C $repository -c core.autocrlf=false archive --format=zip --output=$archive $Commit -- M365Internals/
        Expand-Archive -LiteralPath $archive -DestinationPath $Destination
        $null = New-Item -Path (Split-Path -Parent $metadataPath) -ItemType Directory
        git -C $repository cat-file blob "${Commit}:$metadataSource" > $metadataPath
    }
    finally {
        if (Test-Path -LiteralPath $archive) {
            Remove-Item -LiteralPath $archive
        }
    }
}

$expected = @(git -C $repository ls-tree -r --name-only $Commit -- M365Internals/) + $metadataTarget
$actual = @(Get-ChildItem -LiteralPath $Destination -Recurse -File -Force |
    ForEach-Object { [IO.Path]::GetRelativePath($Destination, $_.FullName).Replace('\', '/') })
if (Compare-Object -ReferenceObject $expected -DifferenceObject $actual -CaseSensitive) {
    throw 'Staged artifact files differ from the release inventory.'
}

# Signing changes the PowerShell files. The packaged registry must retain its original bytes.
$expectedBlob = git -C $repository rev-parse "${Commit}:$metadataSource"
$actualBlob = git -C $repository hash-object --no-filters -- $metadataPath
if ($actualBlob -cne $expectedBlob) {
    throw 'Staged metadata portal-surface-registry.json differs from the release commit.'
}
