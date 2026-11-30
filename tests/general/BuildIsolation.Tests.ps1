Describe 'M365Internals version build isolation' {
    BeforeAll {
        $repository = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $buildScript = Join-Path $repository 'build/vsts-build.ps1'
    }

    BeforeEach {
        $work = Join-Path $TestDrive (New-Guid).Guid
        $source = Join-Path $work 'M365Internals'
        $oldStage = Join-Path $work 'publish/M365Internals'
        $null = New-Item -ItemType Directory -Path $source, $oldStage
        Set-Content -LiteralPath (Join-Path $source 'M365Internals.psd1') -Value '@{ ModuleVersion = "1.0.0" }'
        Set-Content -LiteralPath (Join-Path $oldStage 'retired.ps1') -Value '# Existing workspace file'
        Mock Find-Module { [pscustomobject]@{ Version = '1.2.3' } }
        Mock Publish-Module { throw 'This test never publishes.' }
        $stagedManifests = [Collections.Generic.List[string]]::new()
        Mock Update-ModuleManifest {
            $stagedManifests.Add($Path)
            Test-Path -LiteralPath $Path | Should -BeTrue
            Test-Path -LiteralPath (Join-Path (Split-Path $Path) 'retired.ps1') | Should -BeFalse
        }
    }

    It 'uses a fresh staging directory for each version build and preserves the existing workspace' {
        & $buildScript -WorkingDirectory $work -AutoVersion -SkipPublish
        & $buildScript -WorkingDirectory $work -AutoMinorVersion -SkipPublish

        $stagedManifests.Count | Should -Be 2
        $stagedManifests[0] | Should -Not -Be $stagedManifests[1]
        foreach ($path in $stagedManifests) {
            Test-Path -LiteralPath (Split-Path (Split-Path $path)) | Should -BeFalse
        }

        Test-Path -LiteralPath (Join-Path $oldStage 'retired.ps1') | Should -BeTrue
        Should -Invoke Update-ModuleManifest -Exactly -Times 1 -ParameterFilter { $ModuleVersion -eq '1.2.4' }
        Should -Invoke Update-ModuleManifest -Exactly -Times 1 -ParameterFilter { $ModuleVersion -eq '1.3.0' }
        Should -Invoke Publish-Module -Exactly -Times 0
    }

    It 'stops after a staging copy error and cleans its staging directory' {
        $failedStages = [Collections.Generic.List[string]]::new()
        Mock Copy-Item {
            $failedStages.Add((Split-Path $Destination))
            throw 'Synthetic staging failure'
        }

        { & $buildScript -WorkingDirectory $work -AutoVersion -SkipPublish } | Should -Throw '*Synthetic staging failure*'
        $failedStages.Count | Should -Be 1
        Test-Path -LiteralPath $failedStages[0] | Should -BeFalse
        Should -Invoke Find-Module -Exactly -Times 0
        Should -Invoke Publish-Module -Exactly -Times 0
    }

    It 'keeps all ordinary version workflows explicitly publication-free' {
        $workflows = Get-ChildItem -LiteralPath (Join-Path $repository '.github/workflows') -Filter 'build-autoupdate-*.yml'
        $workflows.Count | Should -Be 3
        foreach ($workflow in $workflows) {
            $yaml = Get-Content -LiteralPath $workflow.FullName -Raw
            $yaml | Should -Match 'vsts-build\.ps1 -SkipPublish -Auto(?:Major|Minor)?Version\b'
            $yaml | Should -Not -Match '(?i)APIKEY'
        }
    }
}
