param (
    [string]
    $Repository = 'PSGallery',

    [ValidateSet('All', 'General', 'Function')]
    [string]$Suite = 'All'
)

$repositoryRoot = Join-Path $PSScriptRoot '..'
$moduleRoot = Join-Path $repositoryRoot 'M365Internals'

# List of required modules
$pesterVersion = [version]'6.2.0'
$modules = @('Pester')
if ($Suite -ne 'Function') { $modules += 'PSScriptAnalyzer' }

# Automatically add missing dependencies
$data = Import-PowerShellDataFile -Path (Join-Path $moduleRoot 'M365Internals.psd1')
foreach ($dependency in $data.RequiredModules) {
    if ($dependency -is [string]) {
        if ($modules -contains $dependency) { continue }
        $modules += $dependency
    } else {
        if ($modules -contains $dependency.ModuleName) { continue }
        $modules += $dependency.ModuleName
    }
}

foreach ($module in $modules) {
    $versionParameters = @{}
    $availableModules = Get-Module -ListAvailable -Name $module
    if ($module -eq 'Pester') {
        if (Get-Module Pester | Where-Object Version -ne $pesterVersion) {
            throw "Pester $pesterVersion requires a fresh PowerShell session when another Pester version is loaded."
        }
        $versionParameters.RequiredVersion = $pesterVersion
        $availableModules = $availableModules | Where-Object Version -eq $pesterVersion
    }
    $availableModule = $availableModules | Sort-Object Version -Descending | Select-Object -First 1

    if (-not $availableModule) {
        Write-Host "Installing missing module $module" -ForegroundColor Cyan
        Install-Module $module @versionParameters -Force -AllowClobber -Scope CurrentUser -SkipPublisherCheck -Repository $Repository -ErrorAction Stop
    } else {
        Write-Host "Using available module $($availableModule.Name) $($availableModule.Version)" -ForegroundColor Cyan
    }

    Import-Module $module @versionParameters -Force -ErrorAction Stop
}
