Describe 'PR validation for Pester discovery errors' {
    It 'reports <Scenario> through the wrapper while retaining test counts and XML' -ForEach @(
        @{
            Scenario = 'a discovery failure alongside a passing file'
            FunctionFixture = 'throw "Synthetic discovery failure"'
            ExpectedError = '*Broken.Tests.ps1: Synthetic discovery failure*'
            ExpectedTotal = 1
            ExpectedPassed = 1
            ExpectedFailed = 0
        }
        @{
            Scenario = 'an ordinary assertion failure'
            FunctionFixture = 'Describe "Fixture" { It "fails for <Mode>" -ForEach @{ Mode = "JSON" } { 1 | Should -Be 2 } }'
            ExpectedError = '*1 / 2 tests failed!*'
            ExpectedTotal = 2
            ExpectedPassed = 1
            ExpectedFailed = 1
        }
        @{
            Scenario = 'a successful run with isolated manifest imports'
            FunctionFixture = 'Describe "Fixture" { It "starts clean" { Get-FixtureCount | Should -Be 1 } }'
            ExpectedError = $null
            ExpectedTotal = 2
            ExpectedPassed = 2
            ExpectedFailed = 0
        }
        @{
            Scenario = 'an enabled category with no files'
            FunctionFixture = $null
            ExpectedError = '*Function*no tests*'
            ExpectedTotal = 1
            ExpectedPassed = 1
            ExpectedFailed = 0
        }
        @{
            Scenario = 'an enabled category with no runnable cases'
            FunctionFixture = 'Describe "Fixture" { It "is skipped" -Skip { } }'
            ExpectedError = '*Function*no tests*'
            ExpectedTotal = 2
            ExpectedPassed = 1
            ExpectedFailed = 0
        }
    ) {
        $repository = Join-Path $PSScriptRoot '../..'
        $fixture = Join-Path $TestDrive (New-Guid).Guid
        $build = Join-Path $fixture 'build'
        $tests = Join-Path $fixture 'tests'
        $general = Join-Path $tests 'general'
        $functions = Join-Path $tests 'functions'
        $module = Join-Path $fixture 'M365Internals'
        $null = New-Item -ItemType Directory -Path $build, $general, $functions, $module

        Copy-Item -LiteralPath (Join-Path $repository 'build/vsts-validate.ps1'),
            (Join-Path $repository 'build/run-maintainer-validation.ps1') -Destination $build
        Copy-Item -LiteralPath (Join-Path $repository 'tests/pester.ps1') -Destination $tests
        Set-Content -LiteralPath (Join-Path $module 'M365Internals.psd1') -Value '@{ ModuleVersion = "1.0.0"; RootModule = "M365Internals.psm1"; FunctionsToExport = @("Get-FixtureCount") }'
        Set-Content -LiteralPath (Join-Path $module 'M365Internals.psm1') -Value @'
$script:count = 0
function Get-FixtureCount { ++$script:count; $script:count }
function Get-PrivateFixture {}
'@
        Set-Content -LiteralPath (Join-Path $general 'Passing.Tests.ps1') -Value @'
Describe 'Manifest import' {
    It 'exposes only the public fixture and changes module state' {
        (Get-Command -Module M365Internals).Name | Should -BeExactly 'Get-FixtureCount'
        Get-FixtureCount | Should -Be 1
    }
}
'@
        if ($null -ne $FunctionFixture) {
            Set-Content -LiteralPath (Join-Path $functions 'Broken.Tests.ps1') -Value $FunctionFixture
        }

        $pwsh = (Get-Process -Id $PID).Path
        $PSNativeCommandUseErrorActionPreference = $false
        $output = & $pwsh -NoProfile -NonInteractive -File (Join-Path $build 'vsts-validate.ps1') 2>&1
        $exitCode = $LASTEXITCODE

        $results = Join-Path $fixture 'TestResults'
        $summaryPath = Join-Path $results 'Artifacts/maintainer-validation-summary.json'
        $summary = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
        $markdownPath = Join-Path $results 'Artifacts/maintainer-validation-summary.md'
        $markdown = Get-Content -LiteralPath $markdownPath -Raw
        $expectedSuccess = $null -eq $ExpectedError
        if ($expectedSuccess) {
            $exitCode | Should -Be 0 -Because ($output -join [Environment]::NewLine)
            $markdown | Should -BeLike '*Success: True*'
        }
        else {
            $exitCode | Should -Not -Be 0
            $summary.Steps[0].Error | Should -BeLike $ExpectedError
            $markdown | Should -BeLike $ExpectedError
        }
        $summary.Success | Should -Be $expectedSuccess
        $summary.Suites[0].FileName | Should -Be 'Passing.Tests.ps1'
        $summary.Suites[0].DurationSeconds | Should -BeGreaterOrEqual 0
        $markdown | Should -Match 'Passing.Tests.ps1'
        if ($ExpectedFailed) { ($output -join ' ') | Should -Match 'Fixture.fails for JSON' }
        $summary.Steps[0].Success | Should -Be $expectedSuccess
        $summary.Steps[0].TotalCount | Should -Be $ExpectedTotal
        $summary.Steps[0].PassedCount | Should -Be $ExpectedPassed
        $summary.Steps[0].FailedCount | Should -Be $ExpectedFailed
        $summary.Steps[0].SkippedCount | Should -Be ($ExpectedTotal - $ExpectedPassed - $ExpectedFailed)
        $passingXml = [xml](Get-Content -LiteralPath (Join-Path $results 'TEST-Passing.Tests.xml') -Raw)
        $passingXml.SelectSingleNode('//test-case').result | Should -Be 'Success'

        if ($expectedSuccess) {
            $runner = Join-Path $tests 'pester.ps1'
            $output = & $pwsh -NoProfile -NonInteractive -File $runner -Include 'Passing*' 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($output -join [Environment]::NewLine)
            $output = & $pwsh -NoProfile -NonInteractive -File $runner -Include 'NoMatch*' 2>&1
            $LASTEXITCODE | Should -Not -Be 0
            ($output -join ' ') | Should -Match 'No tests'
        }
    }
}
