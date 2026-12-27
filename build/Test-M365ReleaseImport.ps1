[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [string]$ModulePath,

    [string]$ExpectedModulePath
)

$ErrorActionPreference = 'Stop'
$repository = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$relativePath = [IO.Path]::GetRelativePath($repository, (Get-Location).ProviderPath)
if (-not [IO.Path]::IsPathRooted($relativePath) -and $relativePath.Split([IO.Path]::DirectorySeparatorChar)[0] -ne '..') {
    throw 'Smoke test is running inside the checkout.'
}

if (Get-Module -Name M365Internals -All) {
    throw 'Run this check in a fresh process without M365Internals loaded.'
}
if ($PSBoundParameters.ContainsKey('ExpectedModulePath')) {
    $source = (Resolve-Path -LiteralPath $ExpectedModulePath).ProviderPath
    $copy = (Resolve-Path -LiteralPath $ModulePath).ProviderPath
    $expectedFiles = @(Get-ChildItem -LiteralPath $source -Recurse -Force -File |
        ForEach-Object { [IO.Path]::GetRelativePath($source, $_.FullName) })
    $actualFiles = @(Get-ChildItem -LiteralPath $copy -Recurse -Force -File |
        ForEach-Object { [IO.Path]::GetRelativePath($copy, $_.FullName) })
    $differences = Compare-Object -ReferenceObject $expectedFiles -DifferenceObject $actualFiles -CaseSensitive
    foreach ($difference in $differences) {
        if ($difference.SideIndicator -eq '=>') {
            throw "Package added $($difference.InputObject)."
        }
        throw "Package omitted $($difference.InputObject)."
    }
    foreach ($relative in $expectedFiles) {
        $original = Get-FileHash -LiteralPath (Join-Path $source $relative)
        $saved = Get-FileHash -LiteralPath (Join-Path $copy $relative)
        if ($original.Hash -cne $saved.Hash) { throw "Package changed $relative." }
    }
}

$manifestPath = Join-Path $ModulePath 'M365Internals.psd1'
$expected = (Import-PowerShellDataFile -LiteralPath $manifestPath).FunctionsToExport
$module = Import-Module -Name $manifestPath -PassThru
if (Compare-Object -ReferenceObject $expected -DifferenceObject @($module.ExportedCommands.Keys) -CaseSensitive) {
    throw 'Packaged exports differ from the manifest.'
}

$catalog = @(Get-M365AdminCommandCatalog)
if (Compare-Object -ReferenceObject $expected -DifferenceObject $catalog.Cmdlet -CaseSensitive) {
    throw 'Packaged command catalog differs from the manifest.'
}
foreach ($command in $expected) {
    $help = Get-Help -Name "M365Internals\$command" -Full
    if (-not $help.description -or -not $help.examples.example) {
        throw "Missing packaged description or examples for $command."
    }
}
$entry = $catalog | Where-Object Cmdlet -CEQ 'Get-M365AdminAppSetting'
if ($entry.GroupKey -cne 'OrgSettingsAndWorkloads') {
    throw 'Expected Get-M365AdminAppSetting in the packaged command catalog under OrgSettingsAndWorkloads.'
}
"Verified $($catalog.Count) packaged commands, catalog entries and help topics."
