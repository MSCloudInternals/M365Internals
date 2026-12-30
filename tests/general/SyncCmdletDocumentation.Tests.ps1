Describe "Validating cmdlet documentation sync automation" {
	BeforeAll {
		$repoRoot = (Resolve-Path (Join-Path $global:testroot '..')).Path
		$syncScriptPath = Join-Path (Join-Path $repoRoot 'build') 'Sync-CmdletDocumentation.ps1'
		$tempBasePath = [System.IO.Path]::GetTempPath()
		$tempRoot = Join-Path $tempBasePath ("M365Internals-SyncCmdletDocumentation-" + [Guid]::NewGuid().Guid)
		$copyItems = @(
			'M365Internals',
			'M365Ray',
			'M365Ray Firefox',
			'build\metadata',
			'README.md'
		)
		$targets = @(
			'README.md',
			'M365Internals/README.md',
			'M365Internals/M365Internals.psd1',
			'M365Ray/CmdletApiMapping.json',
			'M365Ray Firefox/CmdletApiMapping.json',
			'M365Ray/TrackedRequestPrefixes.json',
			'M365Ray Firefox/TrackedRequestPrefixes.json'
		)

		$null = New-Item -Path $tempRoot -ItemType Directory -Force
		foreach ($item in $copyItems) {
			Copy-Item -Path (Join-Path $repoRoot $item) -Destination (Join-Path $tempRoot $item) -Recurse -Force
		}

		$fileStates = foreach ($target in $targets) {
			[pscustomobject]@{
				Target = $target
				BeforeHash = (Get-FileHash -Path (Join-Path $tempRoot $target) -Algorithm SHA256).Hash
				AfterHash = $null
			}
		}

		Remove-Variable -Name syncError -ErrorAction Ignore
		try {
			& $syncScriptPath -RepositoryRoot $tempRoot
		}
		catch {
			$syncError = $_
		}

		foreach ($state in $fileStates) {
			$state.AfterHash = (Get-FileHash -Path (Join-Path $tempRoot $state.Target) -Algorithm SHA256).Hash
		}
	}

	AfterAll {
		if ($tempRoot -and (Test-Path $tempRoot)) {
			Remove-Item -Path $tempRoot -Recurse -Force
		}
	}

	It "Runs successfully against a synchronized repo snapshot" {
		if ($syncError) {
			$details = @(
				$syncError.Exception.Message
				$syncError.ScriptStackTrace
			) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

			throw ($details -join [Environment]::NewLine)
		}

		$syncError | Should -BeNullOrEmpty
	}

	It "Leaves synchronized files byte-for-byte unchanged when no sync is needed" {
		foreach ($state in $fileStates) {
			$state.AfterHash | Should -Be $state.BeforeHash -Because "$($state.Target) changed during sync"
		}
	}

	It "Repairs Firefox asset byte drift, including unchanged JSON values" {
		$files = 'CmdletApiMapping.json', 'TrackedRequestPrefixes.json', 'panel.js', 'panel.css', 'devtools.js'
		foreach ($file in $files) {
			$copy = Join-Path $tempRoot "M365Ray Firefox/$file"
			[IO.File]::AppendAllText($copy, [Environment]::NewLine)
		}
		& $syncScriptPath -RepositoryRoot $tempRoot
		foreach ($file in $files) {
			$source = Join-Path $tempRoot "M365Ray/$file"
			$copy = Join-Path $tempRoot "M365Ray Firefox/$file"
			(Get-FileHash $copy).Hash | Should -Be (Get-FileHash $source).Hash
		}
	}

	It "Rewrites commented prefixes as strict JSON in both browser packages" {
		$source = Join-Path $tempRoot 'M365Ray/TrackedRequestPrefixes.json'
		$copy = Join-Path $tempRoot 'M365Ray Firefox/TrackedRequestPrefixes.json'
		[IO.File]::WriteAllText($source, '/* comment */' + [IO.File]::ReadAllText($source))
		& $syncScriptPath -RepositoryRoot $tempRoot
		foreach ($path in $source, $copy) {
			Test-Json -Json ([IO.File]::ReadAllText($path)) -ErrorAction SilentlyContinue | Should -BeTrue
		}
		(Get-FileHash $copy).Hash | Should -Be (Get-FileHash $source).Hash
	}

	It "Rebuilds both packages byte for byte after deletion, corruption or stale data" {
		$jsonFiles = $fileStates.Where({ $_.Target -like '*.json' })
		foreach ($damage in 'missing', 'corrupt', 'stale', 'unchanged') {
			foreach ($file in $jsonFiles) {
				$path = Join-Path $tempRoot $file.Target
				switch ($damage) {
					'missing' { Remove-Item -LiteralPath $path }
					'corrupt' { [IO.File]::WriteAllText($path, '{broken') }
					'stale' { [IO.File]::WriteAllText($path, '[{"Cmdlet":"Get-M365AdminShellInfo","ApiUri":"https://example.invalid"}]') }
				}
			}
			& $syncScriptPath -RepositoryRoot $tempRoot
			foreach ($file in $jsonFiles) {
				(Get-FileHash -LiteralPath (Join-Path $tempRoot $file.Target)).Hash |
					Should -Be $file.BeforeHash -Because "$damage $($file.Target)"
			}
		}
	}

	Context 'Registry mapping changes' {
		BeforeEach {
			$registryPath = Join-Path $tempRoot 'build/metadata/portal-surface-registry.json'
			$registry = Get-Content -LiteralPath $registryPath -Raw | ConvertFrom-Json
		}

		AfterEach {
			Copy-Item -LiteralPath "$repoRoot/build/metadata/portal-surface-registry.json" -Destination $registryPath
			foreach ($package in 'M365Ray', 'M365Ray Firefox') {
				Copy-Item -LiteralPath "$repoRoot/$package/CmdletApiMapping.json" -Destination "$tempRoot/$package"
			}
		}

		It "Uses the exact registry order and fields, including aliases" {
			$mapping = $registry.CmdletMappingOverrides
			$alias = $mapping | Where-Object { $_.Parameters.Name -eq 'fixed:OfficeOnline' }
			$registry.CmdletMappingOverrides = @($mapping[-1], $alias, $mapping[0])
			$registry | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $registryPath
			& $syncScriptPath -RepositoryRoot $tempRoot
			foreach ($package in 'M365Ray', 'M365Ray Firefox') {
				$actual = Get-Content -LiteralPath "$tempRoot/$package/CmdletApiMapping.json" -Raw | ConvertFrom-Json
				($actual | ConvertTo-Json -Depth 10) | Should -BeExactly ($registry.CmdletMappingOverrides | ConvertTo-Json -Depth 10)
			}
		}

		It "Rejects <Problem> before writing browser files" -ForEach @(
			@{ Problem = 'a missing mapping list'; ExpectedMessage = '*InvalidMappingList*' }
			@{ Problem = 'a missing getter'; ExpectedMessage = '*missing exported getter*Get-Missing*' }
			@{ Problem = 'an unknown mapping field'; ExpectedMessage = '*UnknownMappingField*CmdletMappingOverrides/*MatchBodyInclude*' }
			@{ Problem = 'a duplicate'; ExpectedMessage = '*DuplicateCmdletMapping*' }
			@{ Problem = 'an invalid route'; ExpectedMessage = '*UnknownPlaceholder*ProductId*' }
			@{ Problem = 'an invalid query'; ExpectedMessage = '*UnknownPlaceholder*EntityName*' }
		) {
			$mapping = $registry.CmdletMappingOverrides
			switch ($Problem) {
				'a missing mapping list' { $registry.PSObject.Properties.Remove('CmdletMappingOverrides') }
				'a missing getter' { $mapping[0].Cmdlet = 'Get-Missing' }
				'an unknown mapping field' { $mapping[0] | Add-Member -NotePropertyName MatchBodyInclude -NotePropertyValue @('example') }
				'a duplicate' { $registry.CmdletMappingOverrides += $mapping[0] }
				'an invalid route' { ($mapping | Where-Object { $_.Parameters.ProductId }).Parameters.ProductId = 'route:Other' }
				'an invalid query' { ($mapping | Where-Object { $_.Parameters.EntityName }).Parameters.EntityName = 'query:other' }
			}
			$registry | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $registryPath
			$path = Join-Path $tempRoot 'M365Ray/CmdletApiMapping.json'
			[IO.File]::WriteAllText($path, 'untouched')
			$original = (Get-FileHash $path).Hash
			{ & $syncScriptPath -RepositoryRoot $tempRoot } | Should -Throw -ExpectedMessage $ExpectedMessage
			(Get-FileHash $path).Hash | Should -Be $original
		}
	}
}
