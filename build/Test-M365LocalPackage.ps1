#Requires -Version 7.6
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ModulePath
)

$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $ModulePath).ProviderPath
if (-not (Test-Path -LiteralPath (Join-Path $source 'metadata/portal-surface-registry.json') -PathType Leaf)) {
    throw 'The staged metadata registry is required. Run Stage-M365Release.ps1 first.'
}
$version = (Import-PowerShellDataFile -LiteralPath (Join-Path $source 'M365Internals.psd1')).ModuleVersion
$repository = 'M365Local' + [guid]::NewGuid().ToString('N')
$root = [IO.Directory]::CreateTempSubdirectory('m365-package-').FullName
$registered = $false
try {
    $feed = (New-Item -ItemType Directory -Path (Join-Path $root 'feed')).FullName
    $modules = (New-Item -ItemType Directory -Path (Join-Path $root 'Modules')).FullName
    $local = Register-PSResourceRepository -Name $repository -Uri $feed -Trusted -PassThru
    $registered = $true
    if (-not $local.Uri.IsFile -or $local.Uri.LocalPath.TrimEnd([IO.Path]::DirectorySeparatorChar) -ne $feed) {
        throw 'Expected the temporary local package feed.'
    }

    # End the PSResourceGet process before cleanup so Windows releases the .nupkg handle.
    $pwsh = (Get-Process -Id $PID).Path
    $package = {
        param($source, $repository, $version, $modules)
        $ErrorActionPreference = 'Stop'
        Publish-PSResource -Path $source -Repository $repository
        Save-PSResource -Name M365Internals -Version $version -Repository $repository -Path $modules -Quiet
    }
    & $pwsh -NoProfile -NonInteractive -CommandWithArgs $package.ToString() $source $repository $version $modules
    if ($LASTEXITCODE -ne 0) { throw 'Local package round trip failed.' }
    $installed = Join-Path $modules "M365Internals/$version"
    Push-Location -LiteralPath $root
    try {
        & $pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Test-M365ReleaseImport.ps1') -ModulePath $installed -ExpectedModulePath $source
        if ($LASTEXITCODE -ne 0) { throw 'Packaged module failed clean import.' }
    }
    finally {
        Pop-Location
    }
}
finally {
    try {
        if ($registered) { Unregister-PSResourceRepository -Name $repository }
    }
    finally {
        # Windows can briefly retain a sharing lock on the saved package.
        for ($attempt = 1; ; $attempt++) {
            try {
                Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
                break
            }
            catch [System.IO.IOException] {
                if (-not $IsWindows -or ($_.Exception.HResult -band 0xffff) -ne 32 -or $attempt -ge 6) { throw }
                Start-Sleep -Milliseconds (200 * $attempt)
            }
        }
    }
}
