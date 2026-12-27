Describe "Validating the module manifest" {
	$moduleRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../M365Internals')).Path
	$manifestPath = Join-Path $moduleRoot 'M365Internals.psd1'
	$manifest = Import-PowerShellDataFile -LiteralPath $manifestPath
	Context "Basic resources validation" {
		It "Explicitly exports no cmdlets, aliases or variables" -TestCases @{ manifest = $manifest } {
			foreach ($key in 'CmdletsToExport', 'AliasesToExport', 'VariablesToExport') {
				$manifest[$key] -is [array] | Should -BeTrue -Because "$key must be an explicit array"
				$manifest[$key].Count | Should -Be 0 -Because "$key must be empty"
			}
		}

		It "Exports exactly the declared functions on cold import and leaves Utility usable" -TestCases @{ manifestPath = $manifestPath; manifest = $manifest } {
			$pwsh = Join-Path $PSHOME ($IsWindows ? 'pwsh.exe' : 'pwsh')
			$probe = {
				$ErrorActionPreference = 'Stop'
				# Using a Utility cmdlet before import would mask unintended re-exports.
				if (Get-Module Microsoft.PowerShell.Utility) { throw 'Utility was already loaded' }
				$module = Import-Module -Name $args[0] -PassThru
				@{
					Commands = @($module.ExportedCommands.Keys)
					Functions = @($module.ExportedFunctions.Keys)
					Variables = $module.ExportedVariables.Count
					JsonSource = (Get-Command ConvertTo-Json).Source
				} | ConvertTo-Json -Compress
			}
			$output = & $pwsh -NoProfile -NonInteractive -CommandWithArgs $probe.ToString() $manifestPath
			$LASTEXITCODE | Should -Be 0
			$exports = $output | ConvertFrom-Json
			Compare-Object $manifest.FunctionsToExport $exports.Commands -CaseSensitive | Should -BeNullOrEmpty
			Compare-Object $manifest.FunctionsToExport $exports.Functions -CaseSensitive | Should -BeNullOrEmpty
			$exports.Variables | Should -Be 0
			$exports.JsonSource | Should -Be 'Microsoft.PowerShell.Utility'
		}

		It "Installs from the README once and imports by name in a fresh shell" -TestCases @{ moduleRoot = $moduleRoot; manifest = $manifest } {
			$pwsh = Join-Path $PSHOME ($IsWindows ? 'pwsh.exe' : 'pwsh')
			$readme = Get-Content -LiteralPath (Join-Path (Split-Path $moduleRoot) 'README.md') -Raw
			$installation = [regex]::Match($readme, '(?ms)^## Installation\r?\n(.*?)(?=^## |\z)').Groups[1].Value
			$snippet = [regex]::Match($installation, '(?ms)^### Optional current-user installation\r?\n.*?^```powershell\r?\n(.*?)^```\r?$').Groups[1].Value
			$snippet | Should -Not -BeNullOrEmpty

			$clone = Join-Path $TestDrive 'trusted clone'
			$unrelated = Join-Path $TestDrive 'unrelated directory'
			$userRoot = Join-Path $TestDrive 'temporary user'
			$modules = Join-Path $userRoot ($IsWindows ? 'Documents/PowerShell/Modules' : 'powershell/Modules')
			$destination = Join-Path $modules 'M365Internals'
			$null = New-Item -ItemType Directory -Path $clone, $unrelated
			Copy-Item -LiteralPath $moduleRoot -Destination $clone -Recurse

			$install = {
				param($userRoot, $modules, $snippet)
				# Redirect both platform lookups in this child only. Keep a decoy first on PSModulePath.
				$env:XDG_DATA_HOME = $userRoot
				$PROFILE.CurrentUserAllHosts = Join-Path $userRoot 'Documents/PowerShell/profile.ps1'
				$env:PSModulePath = $userRoot, $modules, (Join-Path $PSHOME 'Modules') -join [IO.Path]::PathSeparator
				$installModule = [scriptblock]::Create($snippet)
				& $installModule
				$marker = Join-Path $modules 'M365Internals/README.md'
				Set-Content -LiteralPath $marker -Value 'keep this edit' -ErrorAction Stop
				try {
					& $installModule
				} catch {
					$_.FullyQualifiedErrorId
				}
			}
			$output = & $pwsh -NoProfile -NonInteractive -WorkingDirectory $clone -CommandWithArgs $install.ToString() $userRoot $modules $snippet 2>&1
			$LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
			$output | Should -BeExactly 'DirectoryExist,Microsoft.PowerShell.Commands.NewItemCommand'
			Get-Content -LiteralPath (Join-Path $destination 'README.md') | Should -BeExactly 'keep this edit'
			Test-Path -LiteralPath (Join-Path $destination 'M365Internals') | Should -BeFalse

			$probe = {
				$ErrorActionPreference = 'Stop'
				$env:PSModulePath = $args[0], (Join-Path $PSHOME 'Modules') -join [IO.Path]::PathSeparator
				$module = Import-Module -Name M365Internals -PassThru
				@{
					Manifest = (Get-Module -Name M365Internals -ListAvailable).Path
					Root = $module.Path
					Commands = @($module.ExportedCommands.Keys)
					Functions = @($module.ExportedFunctions.Keys)
					Variables = $module.ExportedVariables.Count
				} | ConvertTo-Json -Compress
			}
			$output = & $pwsh -NoProfile -NonInteractive -WorkingDirectory $unrelated -CommandWithArgs $probe.ToString() $modules 2>&1
			$LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
			$loaded = $output | ConvertFrom-Json
			$loaded.Manifest | Should -BeExactly (Join-Path $destination 'M365Internals.psd1')
			$loaded.Root | Should -BeExactly (Join-Path $destination $manifest.RootModule)
			Compare-Object $manifest.FunctionsToExport $loaded.Commands -CaseSensitive | Should -BeNullOrEmpty
			Compare-Object $manifest.FunctionsToExport $loaded.Functions -CaseSensitive | Should -BeNullOrEmpty
			$loaded.Variables | Should -Be 0
		}

		It "Exports all functions in the public folder" -TestCases @{ moduleRoot = $moduleRoot; manifest = $manifest } {
			$publicFunctionPath = Join-Path $moduleRoot 'functions'
			$files = Get-ChildItem $publicFunctionPath -Recurse -File | Where-Object Name -like "*.ps1"
			$fileBaseNames = @($files | ForEach-Object BaseName)
			$exportedFunctions = @($manifest.FunctionsToExport)
			if ($fileBaseNames.Count -eq 0 -and $exportedFunctions.Count -eq 0) {
				$functions = @()
			} else {
				$functions = (Compare-Object -ReferenceObject $fileBaseNames -DifferenceObject $exportedFunctions | Where-Object SideIndicator -Like '<=').InputObject
			}
			$functions | Should -BeNullOrEmpty
		}
		It "Exports no function that isn't also present in the public folder" -TestCases @{ moduleRoot = $moduleRoot; manifest = $manifest } {
			$publicFunctionPath = Join-Path $moduleRoot 'functions'
			$files = Get-ChildItem $publicFunctionPath -Recurse -File | Where-Object Name -like "*.ps1"
			$fileBaseNames = @($files | ForEach-Object BaseName)
			$exportedFunctions = @($manifest.FunctionsToExport)
			if ($fileBaseNames.Count -eq 0 -and $exportedFunctions.Count -eq 0) {
				$functions = @()
			} else {
				$functions = (Compare-Object -ReferenceObject $fileBaseNames -DifferenceObject $exportedFunctions | Where-Object SideIndicator -Like '=>').InputObject
			}
			$functions | Should -BeNullOrEmpty
		}
		
		It "Exports none of its internal functions" -TestCases @{ moduleRoot = $moduleRoot; manifest = $manifest } {
			$internalFunctionPath = Join-Path (Join-Path $moduleRoot 'internal') 'functions'
			$files = Get-ChildItem $internalFunctionPath -Recurse -File -Filter "*.ps1"
			$files | Where-Object BaseName -In $manifest.FunctionsToExport | Should -BeNullOrEmpty
		}
	}
	
	Context "Individual file validation" {
		It "The root module file exists" -TestCases @{ moduleRoot = $moduleRoot; manifest = $manifest } {
			Test-Path (Join-Path $moduleRoot $manifest.RootModule) | Should -Be $true
		}
		
		foreach ($format in $manifest.FormatsToProcess)
		{
			It "The file $format should exist" -TestCases @{ moduleRoot = $moduleRoot; format = $format } {
				Test-Path (Join-Path $moduleRoot $format) | Should -Be $true
			}
		}
		
		foreach ($type in $manifest.TypesToProcess)
		{
			It "The file $type should exist" -TestCases @{ moduleRoot = $moduleRoot; type = $type } {
				Test-Path (Join-Path $moduleRoot $type) | Should -Be $true
			}
		}
		
		foreach ($assembly in $manifest.RequiredAssemblies)
		{
            if ($assembly -like "*.dll") {
                It "The file $assembly should exist" -TestCases @{ moduleRoot = $moduleRoot; assembly = $assembly } {
                    Test-Path (Join-Path $moduleRoot $assembly) | Should -Be $true
                }
            }
            else {
                It "The file $assembly should load from the GAC" -TestCases @{ moduleRoot = $moduleRoot; assembly = $assembly } {
                    { Add-Type -AssemblyName $assembly } | Should -Not -Throw
                }
            }
        }
		
		foreach ($tag in $manifest.PrivateData.PSData.Tags)
		{
			It "Tags should have no spaces in name" -TestCases @{ tag = $tag } {
				$tag -match " " | Should -Be $false
			}
		}
	}
}
