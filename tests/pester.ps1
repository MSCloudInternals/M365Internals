param (
	$TestGeneral = $true,
	
	$TestFunctions = $true,
	
	[ValidateSet('None', 'Normal', 'Detailed', 'Diagnostic')]
	[Alias('Show')]
	$Output = "None",
	
	$Include = "*",
	
	$Exclude = "",

	[switch]$PassThru,

	[ref]$LoadedPesterVersion
)

Write-Host "Starting Tests"

$global:testroot = $PSScriptRoot
$global:__pester_data = @{ }
$repositoryRoot = Join-Path $PSScriptRoot '..'
$moduleRoot = Join-Path $repositoryRoot 'M365Internals'
$testResultsPath = Join-Path $repositoryRoot 'TestResults'
$generalTestPath = Join-Path $PSScriptRoot 'general'
$functionTestPath = Join-Path $PSScriptRoot 'functions'

$pesterVersion = [version]'6.2.0'
if (Get-Module Pester | Where-Object Version -ne $pesterVersion)
{
	throw "Pester $pesterVersion requires a fresh PowerShell session when another Pester version is loaded."
}
$pesterModule = Import-Module Pester -RequiredVersion $pesterVersion -ErrorAction Stop -PassThru
$actualPesterVersion = $pesterModule.Version.ToString()
# Report the import before test setup or execution can fail.
if ($null -ne $LoadedPesterVersion)
{
	$LoadedPesterVersion.Value = $actualPesterVersion
}
Write-Host "Using Pester $actualPesterVersion"

Write-Host  "Creating test result folder"
$null = New-Item -Path $testResultsPath -ItemType Directory -Force

$totalFailed = 0
$totalRun = 0
$suiteResults = New-Object System.Collections.Generic.List[object]

$testresults = @()
$suiteErrors = [System.Collections.Generic.List[string]]::new()
$config = New-PesterConfiguration
$config.TestResult.Enabled = $true

$filtered = $Include -ne '*' -or $Exclude -ne ''
foreach ($category in 'General', 'Function')
{
	$executed = 0
	if ($category -eq 'General')
	{
		if (-not $TestGeneral) { continue }
		Write-Host "Proceeding with general tests"
		$files = Get-ChildItem $generalTestPath | Where-Object Name -like "*.Tests.ps1"
	}
	else
	{
		if (-not $TestFunctions) { continue }
		Write-Host "Proceeding with individual tests"
		$files = Get-ChildItem $functionTestPath -Recurse -File | Where-Object Name -like "*Tests.ps1"
	}

	foreach ($file in $files)
	{
		if ($file.Name -notlike $Include) { continue }
		if ($file.Name -like $Exclude) { continue }

		Write-Host "  Executing $($file.Name)"
		$config.TestResult.OutputPath = Join-Path $testResultsPath "TEST-$($file.BaseName).xml"
		$config.Run.Path = $file.FullName
		$config.Run.PassThru = $true
		$config.Output.Verbosity = $Output
		$timer = [System.Diagnostics.Stopwatch]::StartNew()
		# Keep module state (including the tenant cache) local to one test file.
		Remove-Module M365Internals -ErrorAction Ignore
		Import-Module (Join-Path $moduleRoot 'M365Internals.psd1') -ErrorAction Stop
		$results = Invoke-Pester -Configuration $config
		$timer.Stop()
		foreach ($result in $results)
		{
			$totalRun += $result.TotalCount
			$executed += $result.PassedCount + $result.FailedCount
			$totalFailed += $result.FailedCount
			$suiteResults.Add([pscustomobject]@{
				Category = $category
				FileName = $file.Name
				Path = $file.FullName
				DurationSeconds = [math]::Round($timer.Elapsed.TotalSeconds, 2)
				TotalCount = $result.TotalCount
				PassedCount = $result.PassedCount
				FailedCount = $result.FailedCount
				SkippedCount = $result.SkippedCount
			})

			# Pester counts discovery and block lifecycle errors separately from failed tests.
			$errors = @($result.FailedContainers.ErrorRecord) + @($result.FailedBlocks.ErrorRecord)
			$messages = @(foreach ($errorRecord in $errors) {
				if ($null -ne $errorRecord) {
					([string]$errorRecord).Trim() -replace '\r?\n', ' '
				}
			})
			if ($messages.Count -gt 0) {
				$suiteErrors.Add("$($file.Name): $($messages -join '; ')")
			}
			elseif ($result.FailedCount -eq 0 -and ($result.Result -eq 'Failed' -or $result.Containers.Result -contains 'Failed')) {
				$suiteErrors.Add("$($file.Name): Pester reported a failed suite.")
			}

			$result.Tests | Where-Object Result -eq 'Failed' | ForEach-Object {
				$testresults += [pscustomobject]@{
					File     = $file.Name
					Name     = $_.ExpandedPath
					Result   = $_.Result
					Message  = $_.ErrorRecord.DisplayErrorMessage
				}
			}
		}
	}
	if (-not $filtered -and $executed -eq 0) {
		$suiteErrors.Add("$category category ran no tests.")
	}
}

if ($testresults.Count -gt 0)
{
	$failedSuites = $suiteResults | Where-Object FailedCount -gt 0
	if ($failedSuites.Count -gt 0)
	{
		Write-Host 'Failed suites:'
		($failedSuites | Sort-Object Category, FileName | Format-Table Category, FileName, FailedCount, TotalCount -AutoSize | Out-String).TrimEnd() | Write-Host
	}

	Write-Host 'Failed tests:'
	($testresults | Sort-Object File, Name | Format-List | Out-String).TrimEnd() | Write-Host
}

$summary = [pscustomobject]@{
	RepositoryRoot = $repositoryRoot
	TestResultsPath = $testResultsPath
	TotalCount = $totalRun
	FailedCount = $totalFailed
	PassedCount = [int]($suiteResults | Measure-Object -Property PassedCount -Sum).Sum
	SkippedCount = [int]($suiteResults | Measure-Object -Property SkippedCount -Sum).Sum
	Suites = [object[]]$suiteResults.ToArray()
	ScriptAnalyzer = $global:__pester_data.ScriptAnalyzer
}

if ($suiteErrors.Count -eq 0 -and $summary.PassedCount + $totalFailed -eq 0) {
	$suiteErrors.Add("No tests ran. Check the enabled categories and filters (Include='$Include', Exclude='$Exclude').")
}

if ($totalFailed -eq 0 -and $suiteErrors.Count -eq 0) {
	Write-Host "Discovered $totalRun tests. Passed $($summary.PassedCount), skipped $($summary.SkippedCount), failed 0."
}
else {
	$failureMessage = "$totalFailed / $totalRun tests failed!"
	if ($totalFailed -gt 0) { Write-Host "$totalFailed tests out of $totalRun tests failed!" }
	if ($suiteErrors.Count -gt 0) {
		$suiteErrorMessage = "Pester suite errors: $($suiteErrors -join '; ')"
		Write-Host $suiteErrorMessage
		$failureMessage = if ($totalFailed -gt 0) { "$failureMessage $suiteErrorMessage" } else { $suiteErrorMessage }
	}

	$exception = [System.Exception]::new($failureMessage)
	$exception.Data['PesterSummary'] = $summary
	throw $exception
}

if ($PassThru)
{
	return $summary
}
