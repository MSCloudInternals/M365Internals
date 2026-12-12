Describe 'M365Internals release staging' {
    BeforeAll {
        $repository = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $stager = Join-Path $repository 'build/Stage-M365Release.ps1'
        $commit = git -C $repository rev-parse HEAD
        if ($LASTEXITCODE -ne 0) {
            throw 'Could not resolve the checked-out release commit.'
        }
        $stage = Join-Path $TestDrive 'release'
        & $stager -Commit $commit -Destination $stage
        $modulePath = Join-Path $stage 'M365Internals'
    }

    It 'imports the extracted module and builds its command catalog in a clean process outside the checkout' {
        Push-Location -LiteralPath $stage
        try {
            $pwsh = (Get-Process -Id $PID).Path
            $smokeTest = Join-Path $repository 'build/Test-M365ReleaseImport.ps1'
            & $pwsh -NoProfile -NonInteractive -File $smokeTest -ModulePath $modulePath
            $LASTEXITCODE | Should -Be 0
        }
        finally {
            Pop-Location
        }
    }

    It 'rejects altered staged metadata' {
        $path = Join-Path $modulePath 'metadata/portal-surface-registry.json'
        $original = [IO.File]::ReadAllBytes($path)
        try {
            Add-Content -LiteralPath $path -Value ' '
            { & $stager -Commit $commit -Destination $stage -VerifyOnly } |
                Should -Throw '*Staged metadata portal-surface-registry.json differs from the release commit*'
        }
        finally {
            [IO.File]::WriteAllBytes($path, $original)
        }
    }

    It 'rejects a missing staged module file' {
        $path = Join-Path $modulePath 'M365Internals.psm1'
        $backup = Join-Path $TestDrive 'M365Internals.psm1'
        Move-Item -LiteralPath $path -Destination $backup
        try {
            { & $stager -Commit $commit -Destination $stage -VerifyOnly } |
                Should -Throw '*Staged artifact files differ from the release inventory*'
        }
        finally {
            Move-Item -LiteralPath $backup -Destination $path
        }
    }
}
