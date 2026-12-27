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

    It 'ships the same license notices as the repository' {
        $rootLicense = (Get-Content -Raw -LiteralPath (Join-Path $repository 'LICENSE')).Replace("`r`n", "`n")
        $packageLicense = (Get-Content -Raw -LiteralPath (Join-Path $modulePath 'LICENSE')).Replace("`r`n", "`n")
        $packageLicense | Should -BeExactly $rootLicense
    }

    It 'rejects a missing command outside the original three-command sample' {
        $copy = Join-Path $TestDrive 'partial'
        Copy-Item -LiteralPath $modulePath -Destination $copy -Recurse
        Remove-Item -LiteralPath (Join-Path $copy 'functions/Get-M365AdminTenantSetting.ps1')
        Push-Location -LiteralPath $stage
        try {
            $pwsh = (Get-Process -Id $PID).Path
            $smokeTest = Join-Path $repository 'build/Test-M365ReleaseImport.ps1'
            $messages = & $pwsh -NoProfile -NonInteractive -File $smokeTest -ModulePath $copy 2>&1
            $LASTEXITCODE | Should -Not -Be 0
            ($messages | Out-String) | Should -Match 'Packaged exports differ from the manifest'
        }
        finally {
            Pop-Location
        }
    }

    It 'refuses a source-only package before creating a feed' {
        $source = Join-Path $TestDrive 'unstaged'
        $null = New-Item -ItemType Directory -Path $source
        $scriptPath = Join-Path $repository 'build/Test-M365LocalPackage.ps1'
        { & $scriptPath -ModulePath $source } | Should -Throw '*staged metadata registry is required*'
    }

    It 'rejects a package that <Change> a file before importing' -ForEach @(
        @{ Change = 'added' }
        @{ Change = 'omitted' }
        @{ Change = 'changed' }
    ) {
        $copy = Join-Path $TestDrive "copy-$Change"
        Copy-Item -LiteralPath $modulePath -Destination $copy -Recurse
        $path = Join-Path $copy 'README.md'
        switch ($Change) {
            'added'   { Set-Content -LiteralPath (Join-Path $copy 'extra.txt') -Value 'unexpected' }
            'omitted' { Remove-Item -LiteralPath $path }
            'changed' { Add-Content -LiteralPath $path -Value 'unexpected' }
        }
        Push-Location -LiteralPath $stage
        try {
            $pwsh = (Get-Process -Id $PID).Path
            $smokeTest = Join-Path $repository 'build/Test-M365ReleaseImport.ps1'
            $messages = & $pwsh -NoProfile -NonInteractive -File $smokeTest -ModulePath $copy -ExpectedModulePath $modulePath 2>&1
            $LASTEXITCODE | Should -Not -Be 0
            ($messages | Out-String) | Should -Match "Package $Change "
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
