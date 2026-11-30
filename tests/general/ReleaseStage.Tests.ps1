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
            & $pwsh -NoProfile -NonInteractive -CommandWithArgs '
                $ErrorActionPreference = "Stop"
                $modulePath, $repository = $args
                $relativePath = [IO.Path]::GetRelativePath($repository, (Get-Location).ProviderPath)
                if (-not [IO.Path]::IsPathRooted($relativePath) -and $relativePath.Split([IO.Path]::DirectorySeparatorChar)[0] -ne "..") {
                    throw "Smoke test is running inside the checkout."
                }

                $module = Import-Module -Name (Join-Path $modulePath "M365Internals.psd1") -PassThru
                foreach ($command in "Connect-M365Portal", "Get-M365AdminCommandCatalog", "Get-M365AdminAppSetting") {
                    if (-not $module.ExportedCommands.ContainsKey($command)) {
                        throw "Expected the packaged module to export $command."
                    }
                }

                $entry = Get-M365AdminCommandCatalog -CmdletName Get-M365AdminAppSetting
                if ($entry.Cmdlet -cne "Get-M365AdminAppSetting" -or $entry.GroupKey -cne "OrgSettingsAndWorkloads") {
                    throw "Expected Get-M365AdminAppSetting in the packaged command catalog under OrgSettingsAndWorkloads."
                }
            ' $modulePath $repository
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
