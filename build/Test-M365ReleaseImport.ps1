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

$module = Import-Module -Name (Join-Path $ModulePath 'M365Internals.psd1') -PassThru
foreach ($command in 'Connect-M365Portal', 'Get-M365AdminCommandCatalog', 'Get-M365AdminAppSetting') {
    if (-not $module.ExportedCommands.ContainsKey($command)) {
        throw "Expected the packaged module to export $command."
    }
}

$entry = Get-M365AdminCommandCatalog -CmdletName Get-M365AdminAppSetting
if ($entry.Cmdlet -cne 'Get-M365AdminAppSetting' -or $entry.GroupKey -cne 'OrgSettingsAndWorkloads') {
    throw 'Expected Get-M365AdminAppSetting in the packaged command catalog under OrgSettingsAndWorkloads.'
}
