<#
This script publishes the module to the gallery.
It expects as input an ApiKey authorized to publish the module.

Insert any build steps you may need to take before publishing it here.
#>
param (
	$ApiKey,

	$WorkingDirectory,

	$Repository = 'PSGallery',

	[switch]
	$LocalRepo,

	[switch]
	$SkipPublish,

	[switch]
	$AutoVersion,

	[switch]
	$AutoMinorVersion,

	[switch]
	$AutoMajorVersion
)

#region Handle Working Directory Defaults
if (-not $WorkingDirectory) {
	if ($env:RELEASE_PRIMARYARTIFACTSOURCEALIAS) {
		$WorkingDirectory = Join-Path -Path $env:SYSTEM_DEFAULTWORKINGDIRECTORY -ChildPath $env:RELEASE_PRIMARYARTIFACTSOURCEALIAS
	} else { $WorkingDirectory = $env:SYSTEM_DEFAULTWORKINGDIRECTORY }
}
if (-not $WorkingDirectory) { $WorkingDirectory = Split-Path $PSScriptRoot }
#endregion Handle Working Directory Defaults

# Each invocation owns its staging directory, even on a reused workspace.
$publishDir = [IO.Directory]::CreateTempSubdirectory('m365-build-')
try {
	Write-Host "Creating and populating publishing directory $($publishDir.FullName)"
	$modulePath = Join-Path $publishDir.FullName 'M365Internals'
	Copy-Item -LiteralPath (Join-Path $WorkingDirectory 'M365Internals') -Destination $modulePath -Recurse -ErrorAction Stop

	#region Updating the Module Version
	if ($AutoVersion -or $AutoMinorVersion -or $AutoMajorVersion) {
		Write-Host  "Updating module version numbers."
		try { [version]$remoteVersion = (Find-Module 'M365Internals' -Repository $Repository -ErrorAction Stop).Version }
		catch {
			throw "Failed to access $($Repository) : $_"
		}
		if (-not $remoteVersion) {
			throw "Couldn't find M365Internals on repository $($Repository) : $_"
		}
		if ($AutoMajorVersion) {
			$newMajorNumber = $remoteVersion.Major + 1
			$newMinorNumber = 0
			$newBuildNumber = 0
		} elseif ($AutoMinorVersion) {
			$newMajorNumber = $remoteVersion.Major
			$newMinorNumber = $remoteVersion.Minor + 1
			$newBuildNumber = 0
		} else {
			$newMajorNumber = $remoteVersion.Major
			$newMinorNumber = $remoteVersion.Minor
			$newBuildNumber = $remoteVersion.Build + 1
		}

		Update-ModuleManifest -ErrorAction Stop -Path (Join-Path $modulePath M365Internals.psd1) -ModuleVersion "$($newMajorNumber).$($newMinorNumber).$($newBuildNumber)"
	}
	#endregion Updating the Module Version

	#region Publish
	if ($SkipPublish) { return }
	if ($LocalRepo) {
		# Dependencies must go first
		Write-Host  "Creating Nuget Package for module: PSFramework"
		New-PSMDModuleNugetPackage -ModulePath (Get-Module -Name PSFramework).ModuleBase -PackagePath .
		Write-Host  "Creating Nuget Package for module: M365Internals"
		New-PSMDModuleNugetPackage -ModulePath $modulePath -PackagePath .
	} else {
		# Publish to Gallery
		Write-Host  "Publishing the M365Internals module to $($Repository)"
		Publish-Module -Path $modulePath -NuGetApiKey $ApiKey -Force -Repository $Repository
	}
	#endregion Publish
}
finally {
	Remove-Item -LiteralPath $publishDir.FullName -Recurse -Force
}
