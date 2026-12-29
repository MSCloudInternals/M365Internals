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
}
