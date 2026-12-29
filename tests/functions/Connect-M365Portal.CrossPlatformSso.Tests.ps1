InModuleScope M365Internals {
    Describe 'SSO browser launch through the public commands' {
        BeforeEach {
            $script:browserFile = Join-Path $TestDrive 'Test Chromium'
            $script:profileRoot = Join-Path $TestDrive 'Dedicated Profile'
            $script:tenant = '11111111-2222-3333-4444-555555555555'
            $null = New-Item -ItemType File -Path $script:browserFile -Force
            $script:launch = $null
            Mock Start-Process {
                param($FilePath, $ArgumentList, $WindowStyle, $RedirectStandardError)
                $script:launch = $PSBoundParameters
                $process = [pscustomobject]@{ HasExited = $false }
                $process | Add-Member ScriptMethod Refresh {}
                $process
            }
            Mock Stop-M365BrowserProcess {}
            Mock Start-Sleep {}
            Mock Get-M365BrowserFreeTcpPort { 9333 }
            Mock Get-M365BrowserCdpVersion { @{ webSocketDebuggerUrl = 'ws://127.0.0.1:9333/devtools/browser/test' } }
            Mock Invoke-M365BrowserCdpCommand {
                if ($Method -ne 'Target.createTarget') { throw 'Unexpected debugger command' }
                [pscustomobject]@{ targetId = 'launched' }
            }
            Mock Get-M365BrowserTargetList {
                @{ id = 'launched'; type = 'page'; url = 'https://admin.cloud.microsoft/adminportal?code=query-marker#/private-marker'; webSocketDebuggerUrl = 'ws://localhost/page' }
            }
            Mock Get-M365BrowserCookieJar { @{ value = 'artifact-marker' } }
            Mock New-M365BrowserPortalWebSession { [Microsoft.PowerShell.Commands.WebRequestSession]::new() }
            Mock Invoke-WebRequest {
                @{ Content = "var loginURL = 'https://login.microsoftonline.com/common/authorize?state=login-marker'" }
            }
            Mock Get-M365LoginPageConfig { @{} }
            Mock Connect-M365AuthArtifactSet { 'connected' }
        }

        It 'launches a visible browser with the requested tenant and profile through the wrapper' {
            $output = Connect-M365PortalBySSO -TenantId $script:tenant -Visible -BrowserPath $script:browserFile -ProfilePath $script:profileRoot -UserAgent 'Offline Agent' -SkipValidation -Verbose *>&1
            $output | Should -Contain 'connected'
            ($output | Out-String) | Should -Not -Match 'private-marker|query-marker|login-marker|artifact-marker|Dedicated Profile'
            $script:launch.FilePath | Should -Be $script:browserFile
            $script:launch.ArgumentList | Should -Contain ('--user-data-dir="{0}"' -f $script:profileRoot)
            $script:launch.ArgumentList | Should -Contain '--user-agent="Offline Agent"'
            $script:launch.ArgumentList | Should -Not -Contain '--headless=new'
            $script:launch.ArgumentList[-1] | Should -Be 'about:blank'
            ($script:launch.ArgumentList -join ' ') | Should -Not -Match 'login-marker|authorize'
            Should -Invoke Invoke-M365BrowserCdpCommand -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Target.createTarget' -and $Params.url -eq "https://login.microsoftonline.com/$script:tenant/authorize?state=login-marker"
            }
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 1 -ParameterFilter {
                $TenantId -eq $script:tenant -and $AuthFlow -eq 'SSO' -and $ConnectionPreference -eq 'PreferPortal' -and
                $PortalWebSession -and -not $EstsAuthCookieValue -and -not $EstsWebSession -and $RetainedProfilePath -eq $script:profileRoot -and $SkipValidation
            }
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1
        }

        It 'requires portal completion in <Flow> with <First> first' -ForEach @(
            @{ Flow = 'Browser'; First = 'ESTSAUTHPERSISTENT'; Options = @{ Browser = $true } }
            @{ Flow = 'Browser'; First = 'ESTSAUTH'; Options = @{ Browser = $true } }
            @{ Flow = 'SSO'; First = 'ESTSAUTHPERSISTENT'; Options = @{ SSO = $true } }
            @{ Flow = 'SSO'; First = 'ESTSAUTH'; Options = @{ SSO = $true } }
        ) {
            $script:pollCount = 0
            $script:now = [datetime]'2026-01-01'
            Mock Get-Date { $script:now }
            Mock Start-Sleep { $script:now = $script:now.AddSeconds(10) }
            Mock Get-M365BrowserCookieJar {
                $script:pollCount++
                $names = if ($First -eq 'ESTSAUTH') { 'ESTSAUTH', 'ESTSAUTHPERSISTENT' } else { 'ESTSAUTHPERSISTENT', 'ESTSAUTH' }
                foreach ($name in $names) {
                    if ($script:pollCount -gt 1 -or $name -eq $First) {
                        [pscustomobject]@{ name = $name; value = "private-marker-$name"; domain = 'login.microsoftonline.com' }
                    }
                }
            }
            Mock New-M365BrowserPortalWebSession {}
            Mock Get-M365BrowserInteractiveStartUrl { 'https://admin.cloud.microsoft/' }
            Mock Complete-M365AdminPortalSignIn { throw 'Unexpected bootstrap' }
            $failure = { Connect-M365Portal @Options -BrowserPath $script:browserFile -ProfilePath (Join-Path $TestDrive "Dedicated Profile $Flow $First") -TimeoutSeconds 30 } |
                Should -Throw -ErrorId 'M365PortalBrowserTimeout*' -PassThru
            $failure.Exception.Message | Should -Not -Match 'private-marker|query-marker|Dedicated Profile'
            $failure.Exception.Message | Should -Match 'account.*MFA'
            $script:pollCount | Should -Be 2
            Should -Invoke Connect-M365AuthArtifactSet -Times 0
            Should -Invoke Complete-M365AdminPortalSignIn -Times 0
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1
        }

        It 'distinguishes a lost SSO browser connection from a timeout without exposing details' {
            $script:now = [datetime]'2026-01-01'
            Mock Get-Date { $script:now }
            Mock Get-M365BrowserCookieJar { $script:now = $script:now.AddSeconds(31); throw 'private-marker' }
            $failure = { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath (Join-Path $TestDrive 'Lost connection') -TimeoutSeconds 30 } |
                Should -Throw -ExpectedMessage '*lost its browser connection*' -PassThru
            $failure.Exception.Message | Should -Not -Match 'private-marker|query-marker|MFA'
            Should -Invoke Connect-M365AuthArtifactSet -Times 0
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1
        }

        It 'blocks <Scenario> before publication with SkipValidation' -ForEach @(
            @{ Scenario = 'Browser at Entra'; Options = @{ Browser = $true } }
            @{ Scenario = 'SSO at Entra'; Options = @{ SSO = $true; Visible = $true } }
            @{ Scenario = 'restored portal and pending Entra'; Options = @{ SSO = $true }; Restored = $true }
            @{ Scenario = 'restored portal after the launched tab closed'; Options = @{ Browser = $true }; Restored = $true; Closed = $true }
            @{ Scenario = 'only a restored tab in SSO'; Options = @{ SSO = $true }; Restored = $true; Absent = $true }
            @{ Scenario = 'only a restored tab in Browser'; Options = @{ Browser = $true }; Restored = $true; Absent = $true }
            @{ Scenario = 'navigation back to Entra during polling'; Options = @{ SSO = $true }; Navigated = $true }
            @{ Scenario = 'Browser late poll'; Options = @{ Browser = $true }; Late = $true }
            @{ Scenario = 'SSO late poll'; Options = @{ SSO = $true }; Late = $true }
        ) {
            $script:now = [datetime]'2026-01-01'
            $script:observations = 0
            Mock Get-Date { $script:now }
            Mock Start-Sleep { $script:now = $script:now.AddSeconds(10) }
            Mock Get-M365BrowserInteractiveStartUrl { 'https://login.microsoftonline.com/authorize' }
            Mock Get-M365BrowserTargetList {
                $script:observations++
                if ($Restored) {
                    @{ id = 'old'; type = 'page'; url = 'https://admin.cloud.microsoft/adminportal'; webSocketDebuggerUrl = 'ws://localhost/old' }
                }
                if (-not $Absent -and (-not $Closed -or $script:observations -eq 1)) {
                    $url = if ($Late -or ($Navigated -and $script:observations -eq 1)) {
                        'https://admin.cloud.microsoft/adminportal'
                    } else { 'https://login.microsoftonline.com/authorize' }
                    @{ id = 'launched'; type = 'page'; url = $url; webSocketDebuggerUrl = 'ws://localhost/current' }
                }
            }
            Mock Get-M365BrowserCookieJar {
                if ($Late) { $script:now = $script:now.AddSeconds(21) }
                @{ value = 'retained-marker' }
            }
            # The default session builder would return a complete candidate if reached.
            { Connect-M365Portal @Options -BrowserPath $script:browserFile -ProfilePath (Join-Path $TestDrive $Scenario) -TimeoutSeconds 30 -SkipValidation } |
                Should -Throw -ErrorId 'M365PortalBrowserTimeout*'
            Should -Invoke Connect-M365AuthArtifactSet -Times 0
            if (-not $Navigated) { Should -Invoke New-M365BrowserPortalWebSession -Times 0 }
            if (-not $Late -and -not $Navigated) { Should -Invoke Get-M365BrowserCookieJar -Times 0 }
            Should -Invoke Stop-M365BrowserProcess -Times 1 -Exactly
        }

        It 'tracks only the created <Flow> tab across a lone restored tab, redirects and an unrelated Entra tab on <CompletionRoute>' -ForEach @(
            @{ Flow = 'Browser'; Options = @{ Browser = $true }; CompletionRoute = '/AdminPortal/#/homepage' }
            @{ Flow = 'SSO'; Options = @{ SSO = $true; Visible = $true }; CompletionRoute = '/AdminPortal/#/homepage' }
            @{ Flow = 'Browser'; Options = @{ Browser = $true }; CompletionRoute = '/#/homepage' }
            @{ Flow = 'SSO'; Options = @{ SSO = $true; Visible = $true }; CompletionRoute = '/#/homepage' }
            @{ Flow = 'Browser'; Options = @{ Browser = $true }; CompletionRoute = '/?#/homepage' }
            @{ Flow = 'SSO'; Options = @{ SSO = $true; Visible = $true }; CompletionRoute = '/?#/homepage' }
        ) {
            Mock Get-M365BrowserInteractiveStartUrl { 'https://login.microsoftonline.com/authorize?prompt=select_account' }
            $script:now = [datetime]'2026-01-01'
            $script:step = 0
            Mock Get-Date { $script:now }
            Mock Start-Sleep { $script:step++; $script:now = $script:now.AddSeconds(5) }
            Mock Get-M365BrowserTargetList {
                @{ id = 'old'; type = 'page'; url = 'https://admin.cloud.microsoft/adminportal'; webSocketDebuggerUrl = 'ws://localhost/old' }
                if ($script:step -eq 1) { return }
                @{ id = 'unrelated'; type = 'page'; url = 'https://login.microsoftonline.com/prompt'; webSocketDebuggerUrl = 'ws://localhost/unrelated' }
                $url = if ($script:step -lt 3) { 'https://login.microsoftonline.com/prompt' } else { "https://admin.cloud.microsoft$CompletionRoute" }
                @{ id = 'launched'; type = 'page'; url = $url; webSocketDebuggerUrl = 'ws://localhost/current' }
            }
            Connect-M365Portal @Options -BrowserPath $script:browserFile -ProfilePath (Join-Path $TestDrive "Restored $Flow") -TimeoutSeconds 30 -SkipValidation | Should -Be 'connected'
            $script:step | Should -Be 3
            $script:launch.ArgumentList[-1] | Should -Be 'about:blank'
            $expectedStart = if ($Flow -eq 'Browser') { 'https://login.microsoftonline.com/authorize?prompt=select_account' } else { 'https://admin.cloud.microsoft/' }
            Should -Invoke Invoke-M365BrowserCdpCommand -Exactly -Times 1 -ParameterFilter {
                $Method -eq 'Target.createTarget' -and $WebSocketUrl -eq 'ws://127.0.0.1:9333/devtools/browser/test' -and $Params.url -eq $expectedStart
            }
            Should -Invoke Get-M365BrowserCookieJar -Times 1 -Exactly -ParameterFilter { $WebSocketUrl -eq 'ws://localhost/current' }
            Should -Invoke Get-M365BrowserCookieJar -Times 0 -ParameterFilter { $WebSocketUrl -eq 'ws://localhost/old' }
            Should -Invoke Connect-M365AuthArtifactSet -Times 1 -Exactly
        }

        It 'rejects a missing target identity for <Flow> without consulting restored tabs' -ForEach @(
            @{ Flow = 'Browser'; Options = @{ Browser = $true } }
            @{ Flow = 'SSO'; Options = @{ SSO = $true } }
        ) {
            Mock Get-M365BrowserInteractiveStartUrl { 'https://login.microsoftonline.com/authorize?state=private-marker' }
            Mock Invoke-M365BrowserCdpCommand { [pscustomobject]@{ targetId = ' ' } }
            $failure = { Connect-M365Portal @Options -BrowserPath $script:browserFile -ProfilePath (Join-Path $TestDrive "Missing $Flow") } |
                Should -Throw -ExpectedMessage '*sign-in tab*' -PassThru
            $failure.Exception.Message | Should -Not -Match 'private-marker|login.microsoftonline.com|ws://'
            Should -Invoke Get-M365BrowserTargetList -Times 0
            Should -Invoke Get-M365BrowserCookieJar -Times 0
            Should -Invoke Connect-M365AuthArtifactSet -Times 0
            Should -Invoke Stop-M365BrowserProcess -Times 1 -Exactly
        }

        It 'uses the dedicated default headlessly without a tenant override' {
            Mock Get-M365BrowserDefaultProfilePath { $script:profileRoot }
            Connect-M365Portal -SSO -BrowserPath $script:browserFile -SkipValidation | Should -Be 'connected'
            Should -Invoke Get-M365BrowserDefaultProfilePath -Exactly -Times 1 -ParameterFilter { $Sso }
            $script:launch.ArgumentList | Should -Contain '--headless=new'
            $script:launch.ArgumentList | Should -Not -Contain '--new-window'
            ($script:launch.ArgumentList -join ' ') | Should -Not -Match '--profile-directory=|--incognito|--inprivate'
            $script:launch.ArgumentList | Should -Contain '--remote-debugging-port=9333'
            $script:launch.ArgumentList | Should -Contain ('--user-data-dir="{0}"' -f $script:profileRoot)
            $script:launch.ArgumentList[-1] | Should -Be 'about:blank'
            Should -Invoke Invoke-M365BrowserCdpCommand -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Target.createTarget' -and $Params.url -eq 'https://admin.cloud.microsoft/'
            }
            if ($IsWindows) {
                $script:launch.ArgumentList | Should -Contain '--remote-allow-origins=*'
                $script:launch.ArgumentList | Should -Contain '--disable-features=msEdgeSyncConsent,EdgeSync,msEdgeWelcomePage,msEdgeSidebarV2'
                $script:launch.WindowStyle | Should -Be 'Hidden'
                $script:launch.RedirectStandardError | Should -Be 'NUL'
                Test-Path -LiteralPath (Join-Path $script:profileRoot 'Default/Preferences') | Should -BeTrue
            } else {
                $script:launch.RedirectStandardError | Should -Be '/dev/null'
                $script:launch.ContainsKey('WindowStyle') | Should -BeFalse
                $script:launch.ArgumentList | Should -Not -Contain '--remote-allow-origins=*'
                $script:launch.ArgumentList | Should -Not -Contain '--no-sandbox'
            }
            Should -Invoke Invoke-WebRequest -Times 0 -Exactly
        }

        It 'discards the private profile even after successful sign-in' {
            Connect-M365PortalBySSO -PrivateSession -ResetProfile -BrowserPath $script:browserFile -SkipValidation | Should -Be 'connected'
            $script:launch.ArgumentList | Should -Contain '--incognito'
            $path = ($script:launch.ArgumentList -like '--user-data-dir=*') -replace '^--user-data-dir=|"', ''
            $path | Should -Match 'm365-browser-signin-'
            Test-Path -LiteralPath $path | Should -BeFalse
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 1 -ParameterFilter { -not $RetainedProfilePath }
        }

        It 'reuses the existing Chromium directory in place without reading or migrating profile data' -Skip:$IsWindows {
            $marker = Join-Path $script:profileRoot 'Default/offline-marker'
            $null = New-Item -ItemType File -Path $marker -Force
            Mock Read-M365BrowserJsonConfigurationFile { throw 'Unexpected profile read' }
            Mock Copy-Item { throw 'Unexpected profile copy' }
            Push-Location $TestDrive
            try {
                Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath 'FileSystem::./Dedicated Profile' -SkipValidation | Should -Be 'connected'
            } finally {
                Pop-Location
            }
            $script:launch.ArgumentList | Should -Contain ('--user-data-dir="{0}"' -f $script:profileRoot)
            Test-Path -LiteralPath $marker | Should -BeTrue
            @(Get-ChildItem -LiteralPath $script:profileRoot -Force).Name | Should -Be 'Default'
            Should -Invoke Copy-Item -Times 0 -Exactly
            Should -Invoke Read-M365BrowserJsonConfigurationFile -Times 0 -Exactly
        }

        It 'resets a Windows SSO layout through the wrapper and keeps platform-specific initialization' {
            $root = Join-Path $TestDrive 'SsoEdgeProfile'
            $null = [IO.Directory]::CreateDirectory((Join-Path $root 'Default'))
            $null = [IO.Directory]::CreateDirectory((Join-Path $root 'M365Internals'))
            foreach ($file in 'Local State', 'Default/Preferences', 'M365Internals/Preferences', 'old-marker') {
                [IO.File]::WriteAllText((Join-Path $root $file), '{}')
            }
            Connect-M365PortalBySSO -BrowserPath $script:browserFile -ProfilePath $root -ResetProfile -SkipValidation |
                Should -Be 'connected'
            Test-Path -LiteralPath (Join-Path $root 'old-marker') | Should -BeFalse
            Test-Path -LiteralPath $root -PathType Container | Should -BeTrue
            foreach ($file in 'Local State', 'Default/Preferences', 'M365Internals/Preferences') {
                Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf | Should -Be $IsWindows
            }
        }

        It 'resets only the literal Chromium directory containing <ProfileName>' -Skip:$IsWindows -ForEach @(
            @{ ProfileName = 'Default' }
            @{ ProfileName = 'Profile 2' }
            @{ ProfileName = 'M365Internals' }
        ) {
            $literal = Join-Path $TestDrive 'profile[1]'
            $sibling = Join-Path $TestDrive 'profile1'
            $null = [IO.Directory]::CreateDirectory((Join-Path $literal $ProfileName))
            $null = [IO.Directory]::CreateDirectory($sibling)
            $outside = Join-Path $sibling 'preserve'
            [IO.File]::WriteAllText($outside, 'offline')
            $null = [IO.Directory]::CreateSymbolicLink((Join-Path $literal 'linked-directory'), $sibling)
            [IO.File]::WriteAllText((Join-Path $literal 'Local State'), '{}')
            [IO.File]::WriteAllText((Join-Path $literal "$ProfileName/Preferences"), '{}')
            $marker = Join-Path $literal 'marker'
            [IO.File]::WriteAllText($marker, 'offline')
            $output = Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $literal -ResetProfile -SkipValidation -Verbose *>&1
            $output | Should -Contain 'connected'
            ($output | Out-String) | Should -Not -Match ([regex]::Escape($literal))
            Test-Path -LiteralPath $marker | Should -BeFalse
            Test-Path -LiteralPath $literal -PathType Container | Should -BeTrue
            Test-Path -LiteralPath $outside -PathType Leaf | Should -BeTrue
        }

        It 'accepts a missing or empty directory without deleting it' -Skip:$IsWindows {
            Mock Remove-Item { throw 'Unexpected removal' }
            $script:profileRoot = Join-Path $TestDrive 'empty'
            foreach ($attempt in 1..2) {
                Connect-M365PortalBySSO -BrowserPath $script:browserFile -ProfilePath $script:profileRoot -ResetProfile -SkipValidation | Should -Be 'connected'
                Test-Path -LiteralPath $script:profileRoot -PathType Container | Should -BeTrue
            }
            Should -Invoke Remove-Item -Exactly -Times 0
        }

        It 'preserves an unrelated directory containing <Entry> and keeps its path private' -ForEach @(
            @{ Entry = '.git/config' }
            @{ Entry = 'Local State' }
            @{ Entry = 'Default/Preferences' }
        ) {
            $unrelated = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $marker = Join-Path $unrelated $Entry
            $null = New-Item -Path $marker -ItemType File -Force
            $output = & {
                try {
                    Connect-M365PortalBySSO -BrowserPath $script:browserFile -ProfilePath $unrelated -ResetProfile -Verbose
                } catch {
                    $_
                }
            } *>&1
            @($output)[-1].FullyQualifiedErrorId | Should -BeLike 'M365SsoProfileResetFailed*'
            ($output | Out-String) | Should -Not -Match ([regex]::Escape($unrelated))
            Test-Path -LiteralPath $marker -PathType Leaf | Should -BeTrue
            Should -Invoke Start-Process -Times 0 -Exactly
        }

        It 'rejects a symbolic link at <Link> even when the target looks like Chromium' -Skip:$IsWindows -ForEach @(
            @{ Link = 'parent' }
            @{ Link = 'root' }
            @{ Link = 'Local State' }
            @{ Link = 'Default' }
            @{ Link = 'Default/Preferences' }
        ) {
            $fixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $parent = Join-Path $fixture 'unrelated'
            $root = Join-Path $parent 'profile'
            $null = New-Item -Path (Join-Path $root 'Default/Preferences') -ItemType File -Force
            $null = New-Item -Path (Join-Path $root 'Local State') -ItemType File
            $aliasPath = Join-Path $fixture 'alias'
            $selected = $aliasPath
            if ($Link -eq 'parent') {
                $null = [IO.Directory]::CreateSymbolicLink($aliasPath, $parent)
                $selected = Join-Path $aliasPath 'profile'
            } elseif ($Link -eq 'root') {
                $null = [IO.Directory]::CreateSymbolicLink($aliasPath, $root)
            } else {
                $selected = $root
                $source = Join-Path $root $Link
                Move-Item -LiteralPath $source -Destination $aliasPath
                $null = New-Item -ItemType SymbolicLink -Path $source -Target $aliasPath -ErrorAction Stop
            }
            $failure = { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $selected -ResetProfile } |
                Should -Throw -ErrorId 'M365SsoProfileResetFailed*' -PassThru
            $failure.Exception.Message | Should -Not -Match ([regex]::Escape($TestDrive))
            Test-Path -LiteralPath (Join-Path $root 'Default/Preferences') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $root 'Local State') | Should -BeTrue
            Test-Path -LiteralPath $aliasPath | Should -BeTrue
            Should -Invoke Start-Process -Times 0 -Exactly
        }

        It 'redacts filesystem exceptions during removal and creation' -Skip:$IsWindows {
            $path = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $null = New-Item -Path (Join-Path $path 'Default/Preferences') -ItemType File -Force
            $null = New-Item -Path (Join-Path $path 'Local State') -ItemType File
            Mock Remove-Item { throw "Cannot remove $LiteralPath" }
            $failure = { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $path -ResetProfile } |
                Should -Throw -ErrorId 'M365SsoProfileResetFailed*' -PassThru
            $failure.Exception.Message | Should -Not -Match ([regex]::Escape($path))
            Should -Invoke Remove-Item -Times 1 -Exactly
            $file = Join-Path $path 'Local State'
            $failure = { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $file } |
                Should -Throw -ExpectedMessage 'Cannot prepare the SSO profile*' -PassThru
            $failure.Exception.Message | Should -Not -Match ([regex]::Escape($path))
            Should -Invoke Start-Process -Times 0 -Exactly
        }

        It 'times out without disclosing the page or deleting the persistent profile' -Skip:$IsWindows {
            $script:now = [datetime]'2026-01-01'
            Mock Get-Date { $script:now }
            Mock New-M365BrowserPortalWebSession { $script:now = $script:now.AddSeconds(31) }
            $failure = { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $script:profileRoot -TimeoutSeconds 30 } |
                Should -Throw -ExpectedMessage '*timeout expired*retry with -Visible*' -PassThru
            $failure.Exception.Message | Should -Not -Match 'private-marker|query-marker|artifact-marker|Dedicated Profile'
            Test-Path -LiteralPath $script:profileRoot -PathType Container | Should -BeTrue
            Should -Invoke Get-M365BrowserCookieJar -Exactly -Times 1
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 0
        }

        It 'does not expose launch arguments in a browser startup error' {
            Mock Start-Process { throw "Synthetic failure $ArgumentList" }
            { Connect-M365PortalBySSO -BrowserPath $script:browserFile -ProfilePath $script:profileRoot -TenantId $script:tenant } |
                Should -Throw -ExpectedMessage 'SSO browser launch failed. Check the browser installation and retry.'
            Should -Invoke Get-M365BrowserCdpVersion -Times 0 -Exactly
        }

        It 'rejects a reset of a parent of the working directory' {
            Mock Remove-Item { throw 'Unexpected removal' }
            $child = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'parent/child') -Force
            Push-Location $child.FullName
            try {
                { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath '..' -ResetProfile } |
                    Should -Throw -ErrorId 'M365BrowserProfilePathInvalid*'
            } finally {
                Pop-Location
            }
            Should -Invoke Remove-Item -Times 0 -Exactly
            Should -Invoke Start-Process -Times 0 -Exactly
        }

        It 'rejects a non-filesystem profile before launch' {
            { Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath 'Variable::Profile' -ResetProfile } |
                Should -Throw -ErrorId 'M365BrowserProfilePathInvalid*'
            Should -Invoke Start-Process -Times 0 -Exactly
        }
    }
}
