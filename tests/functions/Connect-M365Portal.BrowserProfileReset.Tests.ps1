InModuleScope M365Internals {
    Describe 'Browser and Windows SSO profile reset' {
        BeforeEach {
            $fixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $root = Join-Path $fixture 'Browser Profile'
            $null = [IO.Directory]::CreateDirectory($fixture)
            Mock Resolve-M365BrowserPath { @{ Name = 'Chromium'; Path = 'offline' } }
            Mock Get-M365BrowserFreeTcpPort { 9333 }
            Mock Get-M365BrowserInteractiveStartUrl { throw 'Offline stop after profile preparation' }
            Mock Start-M365BrowserProcess { throw 'Unexpected browser launch' }
        }

        It 'preserves an unrelated checkout through the public browser wrapper without disclosing its path' {
            $marker = Join-Path $root '.git/config'
            $null = New-Item -Path $marker -ItemType File -Force
            $output = & {
                try {
                    Connect-M365PortalByBrowser -ProfilePath $root -ResetProfile -Verbose
                } catch {
                    $_
                }
            } *>&1
            @($output)[-1].FullyQualifiedErrorId | Should -BeLike 'M365BrowserProfileResetFailed*'
            ($output | Out-String) | Should -Not -Match ([regex]::Escape($root))
            Test-Path -LiteralPath $marker -PathType Leaf | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $root 'Local State') | Should -BeFalse
            Should -Invoke Get-M365BrowserInteractiveStartUrl -Times 0 -Exactly
            Should -Invoke Start-M365BrowserProcess -Times 0 -Exactly
        }

        It 'resets a Windows-layout profile literally and initializes the named browser profile' {
            $literal = Join-Path $fixture 'SsoEdgeProfile[1]'
            $sibling = Join-Path $fixture 'SsoEdgeProfile1'
            $null = [IO.Directory]::CreateDirectory((Join-Path $literal 'Default'))
            $null = [IO.Directory]::CreateDirectory($sibling)
            [IO.File]::WriteAllText((Join-Path $literal 'Local State'), '{}')
            [IO.File]::WriteAllText((Join-Path $literal 'Default/Preferences'), '{}')
            [IO.File]::WriteAllText((Join-Path $literal 'old-marker'), 'offline')
            [IO.File]::WriteAllText((Join-Path $sibling 'keep'), 'offline')
            Push-Location -LiteralPath $fixture
            try {
                { Connect-M365Portal -BrowserSignIn -ResetProfile -ProfilePath 'FileSystem::./SsoEdgeProfile[1]' } |
                    Should -Throw '*Offline stop after profile preparation*'
            } finally {
                Pop-Location
            }
            Test-Path -LiteralPath (Join-Path $literal 'old-marker') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $literal 'Local State') -PathType Leaf | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $literal 'M365Internals/Preferences') -PathType Leaf | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $sibling 'keep') -PathType Leaf | Should -BeTrue
        }

        It 'preserves legacy migration without reset and accepts the resulting named profile on reset' {
            $null = New-Item -Path (Join-Path $root 'Default/marker') -ItemType File -Force
            $null = Resolve-M365BrowserProfileConfiguration -ProfilePath $root
            $migrated = Join-Path $root 'M365Internals/marker'
            Test-Path -LiteralPath $migrated | Should -BeTrue
            $result = Resolve-M365BrowserProfileConfiguration -ProfilePath $root -ResetProfile
            Test-Path -LiteralPath $migrated | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $root 'M365Internals/Preferences') | Should -BeTrue
            $result.ProfilePath | Should -Be $root
            $result.CleanupProfileOnExit | Should -BeFalse
        }

        It 'rejects a directory link at the <Location> before touching a valid profile' -ForEach @(
            @{ Location = 'root' }
            @{ Location = 'parent' }
            @{ Location = 'named profile' }
        ) {
            $null = Resolve-M365BrowserProfileConfiguration -ProfilePath $root
            $aliasPath = Join-Path $fixture 'alias'
            $selected = $root
            $target = $root
            if ($Location -eq 'parent') {
                $target = $fixture
                $aliasPath = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $selected = Join-Path $aliasPath 'Browser Profile'
            } elseif ($Location -eq 'root') {
                $selected = $aliasPath
            } else {
                $target = Join-Path $fixture 'target'
                $aliasPath = Join-Path $root 'M365Internals'
                Move-Item -LiteralPath $aliasPath -Destination $target
            }
            $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
            $null = New-Item -ItemType $linkType -Path $aliasPath -Target $target -ErrorAction Stop
            { Resolve-M365BrowserProfileConfiguration -ProfilePath $selected -ResetProfile } |
                Should -Throw -ErrorId 'M365BrowserProfileResetFailed*'
            Test-Path -LiteralPath $aliasPath | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $root 'M365Internals/Preferences') | Should -BeTrue
        }

        It 'rejects files, provider paths and an ancestor of the working directory before reset' {
            $null = Resolve-M365BrowserProfileConfiguration -ProfilePath $root
            $state = Join-Path $root 'Local State'
            { Resolve-M365BrowserProfileConfiguration -ProfilePath $state -ResetProfile } |
                Should -Throw -ErrorId 'M365BrowserProfileResetFailed*'
            { Resolve-M365BrowserProfileConfiguration -ProfilePath 'Variable::Profile' -ResetProfile } |
                Should -Throw -ErrorId 'M365BrowserProfilePathInvalid*'
            Push-Location -LiteralPath (Join-Path $root 'M365Internals')
            try {
                { Resolve-M365BrowserProfileConfiguration -ProfilePath '..' -ResetProfile } |
                    Should -Throw -ErrorId 'M365BrowserProfilePathInvalid*'
            } finally {
                Pop-Location
            }
            Test-Path -LiteralPath $state -PathType Leaf | Should -BeTrue
        }

        It 'never resets the persistent browser profile in private mode' {
            Mock Reset-M365BrowserProfileDirectory { throw 'Unexpected reset' }
            { Resolve-M365BrowserProfileConfiguration -PrivateSession -ResetProfile -ProfilePath $root } |
                Should -Throw '*Do not combine -PrivateSession with -ProfilePath*'
            $result = Resolve-M365BrowserProfileConfiguration -PrivateSession -ResetProfile
            try {
                $result.UsePrivateSession | Should -BeTrue
                $result.CleanupProfileOnExit | Should -BeTrue
                Should -Invoke Reset-M365BrowserProfileDirectory -Times 0 -Exactly
            } finally {
                Remove-Item -LiteralPath $result.ProfilePath -Force
            }
        }
    }
}
