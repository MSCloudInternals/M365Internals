Describe 'Maintainer validation helper exits' {
    BeforeAll {
        $validationScript = Join-Path $PSScriptRoot '../../build/run-maintainer-validation.ps1'
        $powerShell = (Get-Process -Id $PID).Path
        function Invoke-ValidationFixture($PriorExitCode, $Helpers) {
            $arguments = '-NoProfile -NonInteractive -File "{0}" -PriorExitCode {1} -Helpers {2}' -f $runnerPath, $PriorExitCode, $Helpers
            $process = Start-Process -FilePath $powerShell -ArgumentList $arguments -Wait -PassThru -NoNewWindow `
                -RedirectStandardOutput $outputPath -RedirectStandardError $errorPath
            return $process.ExitCode
        }
    }

    BeforeEach {
        $workspace = Join-Path $TestDrive (New-Guid).Guid
        $buildPath = Join-Path $workspace 'build'
        $null = New-Item -ItemType Directory -Path $buildPath
        Copy-Item -LiteralPath $validationScript -Destination $buildPath

        Set-Content -LiteralPath (Join-Path $buildPath 'Return.ps1') -Value 'return'
        Set-Content -LiteralPath (Join-Path $buildPath 'ExitZero.ps1') -Value 'exit 0'
        Set-Content -LiteralPath (Join-Path $buildPath 'ExitSeven.ps1') -Value 'exit 7'
        Set-Content -LiteralPath (Join-Path $buildPath 'HandledNativeExit.ps1') -Value '& (Get-Process -Id $PID).Path -NoProfile -Command ''exit 9'''
        Set-Content -LiteralPath (Join-Path $buildPath 'Throw.ps1') -Value "throw 'Synthetic helper error'"
        Set-Content -LiteralPath (Join-Path $buildPath 'Later.ps1') -Value "`$null = New-Item -ItemType File -Path (Join-Path `$PSScriptRoot 'ran-later')"
        $runnerPath = Join-Path $buildPath 'Invoke-Fixture.ps1'
        Set-Content -LiteralPath $runnerPath -Value @'
param ([int]$PriorExitCode, [string]$Helpers)
$ErrorActionPreference = 'Stop'
$global:LASTEXITCODE = $PriorExitCode
& (Join-Path $PSScriptRoot 'run-maintainer-validation.ps1') -SkipPester -PassThru -LiveScript ($Helpers -split ',') |
    ConvertTo-Json -Depth 10 -Compress
'@

        $artifactPath = Join-Path $workspace 'TestResults/Artifacts'
        $outputPath = Join-Path $workspace 'stdout.txt'
        $errorPath = Join-Path $workspace 'stderr.txt'
    }

    It 'reports success for <Helper> with prior exit code <PriorExitCode>' -TestCases @(
        @{ Helper = 'Return.ps1'; PriorExitCode = 0 }
        @{ Helper = 'ExitZero.ps1'; PriorExitCode = 0 }
        @{ Helper = 'Return.ps1'; PriorExitCode = 42 }
        @{ Helper = 'ExitZero.ps1'; PriorExitCode = 42 }
        @{ Helper = 'HandledNativeExit.ps1'; PriorExitCode = 0 }
    ) {
        Invoke-ValidationFixture $PriorExitCode $Helper | Should -Be 0
        $output = Get-Content -LiteralPath $outputPath -Raw

        $json = Get-Content -LiteralPath (Join-Path $artifactPath 'maintainer-validation-summary.json') -Raw
        $markdown = Get-Content -LiteralPath (Join-Path $artifactPath 'maintainer-validation-summary.md') -Raw
        $summary = $json | ConvertFrom-Json
        ($output | ConvertFrom-Json | ConvertTo-Json -Depth 10) | Should -Be $json.TrimEnd()
        $summary.Success | Should -BeTrue
        $summary.Steps.Count | Should -Be 1
        $summary.Steps[0].Name | Should -Be $Helper
        $summary.Steps[0].Success | Should -BeTrue
        $markdown | Should -Match '(?m)^- Success: True'
        $markdown | Should -Match ('\| ' + [regex]::Escape($Helper) + ' \| Live \| True \|')
    }

    It 'reports failure for <Helper> and stops the helper sequence' -TestCases @(
        @{ Helper = 'ExitSeven.ps1'; ErrorText = 'The live validation script ''ExitSeven.ps1'' exited with code 7.' }
        @{ Helper = 'Throw.ps1'; ErrorText = 'Synthetic helper error' }
    ) {
        Invoke-ValidationFixture 0 "Return.ps1,$Helper,Later.ps1" | Should -Be 1
        Get-Content -LiteralPath $outputPath -Raw | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $buildPath 'ran-later') | Should -BeFalse

        $summary = Get-Content -LiteralPath (Join-Path $artifactPath 'maintainer-validation-summary.json') -Raw | ConvertFrom-Json
        $markdown = Get-Content -LiteralPath (Join-Path $artifactPath 'maintainer-validation-summary.md') -Raw
        $summary.Success | Should -BeFalse
        $summary.Steps.Count | Should -Be 2
        $summary.Steps[0].Success | Should -BeTrue
        $summary.Steps[1].Name | Should -Be $Helper
        $summary.Steps[1].Success | Should -BeFalse
        $summary.Steps[1].Error | Should -Be $ErrorText
        $markdown | Should -Match '(?m)^- Success: False'
        $markdown | Should -Match ('\| ' + [regex]::Escape($Helper) + ' \| Live \| False \|.*' + [regex]::Escape($ErrorText))
        $markdown | Should -Not -Match 'Later\.ps1'
    }
}
