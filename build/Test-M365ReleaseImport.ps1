[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [string]$ModulePath
)

$ErrorActionPreference = 'Stop'
$repository = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$relativePath = [IO.Path]::GetRelativePath($repository, (Get-Location).ProviderPath)
if (-not [IO.Path]::IsPathRooted($relativePath) -and $relativePath.Split([IO.Path]::DirectorySeparatorChar)[0] -ne '..') {
    throw 'Smoke test is running inside the checkout.'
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
Write-Output "Verified $($catalog.Count) packaged commands, catalog entries and help topics."
