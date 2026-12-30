Describe 'Browser entry point in a fresh PowerShell process' {
    It 'reaches browser discovery with only M365Internals imported' {
        $manifest = Join-Path (Get-Module M365Internals).ModuleBase 'M365Internals.psd1'
        $fixturePath = Join-Path $TestDrive 'Test-M365ColdStartup.ps1'
        $missingBrowser = Join-Path $TestDrive 'missing-browser'
        @'
param($Manifest, $BrowserPath, $ProfilePath)
$ErrorActionPreference = 'Stop'
Import-Module $Manifest
try {
    $null = Connect-M365Portal -BrowserSignIn -BrowserPath $BrowserPath -ProfilePath $ProfilePath
} catch {
    if ($_.Exception.Message -ne "Browser executable '$BrowserPath' was not found. Specify a valid path or command name.") {
        throw
    }
    if ([IO.Directory]::Exists($ProfilePath)) {
        throw 'Browser discovery unexpectedly created the profile directory.'
    }
    'BrowserDiscoveryReached'
    exit 0
}
throw 'Connection unexpectedly succeeded.'
'@ | Set-Content -LiteralPath $fixturePath

        $powerShellPath = (Get-Process -Id $PID).Path
        $result = & $powerShellPath -NoProfile -NonInteractive -File $fixturePath $manifest $missingBrowser (Join-Path $TestDrive 'profile')
        $LASTEXITCODE | Should -Be 0
        $result | Should -Be 'BrowserDiscoveryReached'
    }
}

InModuleScope M365Internals {
    Describe 'browser startup diagnostics' {
        It 'reports an already-exited browser before polling DevTools' {
            $process = [pscustomobject]@{ HasExited = $true }
            $process | Add-Member -MemberType ScriptMethod -Name Refresh -Value {}
            Mock Invoke-RestMethod { throw 'should not execute' }
            { Get-M365BrowserCdpVersion -Port 1234 -Process $process } | Should -Throw '*launch failed*exited*'
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
        }

        It 'reports startup timeout without exposing transport errors' {
            $script:clock = [datetime]::UtcNow
            Mock Get-Date { $script:clock = $script:clock.AddSeconds(30); $script:clock }
            Mock Start-Sleep {}
            Mock Invoke-RestMethod { throw 'private transport details' }
            $failure = { Get-M365BrowserCdpVersion -Port 1234 -TimeoutSeconds 1 } | Should -Throw -PassThru
            ($failure.Exception.Message -like '*startup failed*did not become ready*') | Should -BeTrue -Because 'the error must identify the failed step'
            $containsPrivateData = $failure.Exception.Message -match 'private transport details'
            $containsPrivateData | Should -BeFalse -Because 'the error must omit private browser data'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
        }
    }

    Describe 'browser sign-in diagnostics' {
        BeforeAll {
            function Assert-BrowserSignInFailure {
                param([string]$ExpectedMessage)

                $failure = { Invoke-M365BrowserAuthentication -TimeoutSeconds 30 } | Should -Throw -PassThru
                $message = $failure.Exception.Message
                ($message -like $ExpectedMessage) | Should -BeTrue -Because 'the error must identify the failed step'
                $containsPrivateData = $message -match 'ws://|example\.invalid|private-marker|private (launch|connection) details|unsupported browser command'
                $containsPrivateData | Should -BeFalse -Because 'the error must omit private browser data'
            }
        }

        BeforeEach {
            $script:clock = [datetime]::UtcNow
            $script:fakeBrowser = [pscustomobject]@{ HasExited = $false }
            $script:fakeBrowser | Add-Member -MemberType ScriptMethod -Name Refresh -Value {}
            Mock Resolve-M365BrowserPath { [pscustomobject]@{ Name = 'Edge'; Path = 'edge.exe' } }
            Mock Get-M365BrowserFreeTcpPort { 1234 }
            Mock Resolve-M365BrowserProfileConfiguration {
                [pscustomobject]@{ ProfilePath = 'C:\TestProfile'; UsePrivateSession = $false; CleanupProfileOnExit = $false }
            }
            Mock Get-M365BrowserInteractiveStartUrl { 'https://admin.cloud.microsoft/' }
            Mock Get-M365BrowserLaunchArgumentList { @('example') }
            Mock Test-M365BrowserProcessOutputSuppression { $false }
            Mock Start-M365BrowserProcess { $script:fakeBrowser }
            Mock Stop-M365BrowserProcess {}
            Mock Remove-M365BrowserProcessRedirectFiles {}
            Mock Get-M365BrowserCdpVersion { [pscustomobject]@{ webSocketDebuggerUrl = 'ws://127.0.0.1:1234/devtools/browser/test' } }
            Mock Get-M365BrowserTargetList {
                @{ type = 'page'; id = 'flow'; url = 'https://admin.cloud.microsoft/adminportal'; webSocketDebuggerUrl = 'ws://127.0.0.1:1234/devtools/browser/test' }
            }
            Mock Start-Sleep { $script:clock = $script:clock.AddSeconds(15) }
            Mock Get-Date { $script:clock }
            Mock Invoke-M365BrowserCdpCommand { [pscustomobject]@{ cookies = @() } }
            Mock Invoke-M365BrowserCdpCommand { [pscustomobject]@{ targetId = 'flow' } } -ParameterFilter { $Method -eq 'Target.createTarget' }
            Mock New-M365BrowserPortalWebSession { $null }
        }

        It 'rejects <Case> as proof of admin application completion' -ForEach @(
            @{ Case = 'the root page'; Url = 'https://admin.cloud.microsoft/' }
            @{ Case = 'an error page'; Url = 'https://admin.cloud.microsoft/#/error' }
            @{ Case = 'a lookalike fragment'; Url = 'https://admin.cloud.microsoft/#/homepage-other' }
            @{ Case = 'a query before the fragment'; Url = 'https://admin.cloud.microsoft/?test=auth#/homepage' }
            @{ Case = 'a landing page with the homepage fragment'; Url = 'https://admin.cloud.microsoft/landing#/homepage' }
            @{ Case = 'a login redirect'; Url = 'https://admin.cloud.microsoft/login?ru=/adminportal' }
            @{ Case = 'a landing page'; Url = 'https://admin.cloud.microsoft/landing' }
            @{ Case = 'a data stream'; Url = 'https://admin.cloud.microsoft/adminportal/home/ClassicModernAdminDataStream' }
            @{ Case = 'a lookalike path'; Url = 'https://admin.cloud.microsoft/adminportal-other' }
            @{ Case = 'a lookalike host'; Url = 'https://admin.cloud.microsoft.example.invalid/adminportal' }
            @{ Case = 'user information'; Url = 'https://other@admin.cloud.microsoft/adminportal' }
            @{ Case = 'an insecure scheme'; Url = 'http://admin.cloud.microsoft/adminportal' }
            @{ Case = 'a nonstandard port'; Url = 'https://admin.cloud.microsoft:444/adminportal' }
        ) {
            Mock Get-M365BrowserTargetList {
                @{ type = 'page'; id = 'flow'; url = $Url; webSocketDebuggerUrl = 'ws://localhost/flow' }
            }
            (Get-M365BrowserPreferredTargetContext -Port 1234 -TargetId 'flow').IsAdminApplication | Should -BeFalse
        }

        It 'requires a stable page identity and a fresh target list' {
            Mock Get-M365BrowserTargetList {
                @{ type = 'page'; url = 'https://admin.cloud.microsoft/adminportal'; webSocketDebuggerUrl = 'ws://localhost/test' }
            }
            (Get-M365BrowserPreferredTargetContext -Port 1234 -TargetId 'flow').IsAdminApplication | Should -BeFalse
            Mock Get-M365BrowserTargetList { throw 'unavailable' }
            Test-M365BrowserSignInCompletion -Port 1234 -TargetId 'flow' -Deadline $script:clock.AddSeconds(5) | Should -BeFalse
        }

        It 'rejects a final target check that returns at the deadline' {
            Mock Get-M365BrowserTargetList {
                $script:clock = $script:clock.AddSeconds(5)
                @{ type = 'page'; id = 'flow'; url = 'https://admin.cloud.microsoft/adminportal'; webSocketDebuggerUrl = 'ws://localhost/test' }
            }
            Test-M365BrowserSignInCompletion -Port 1234 -TargetId 'flow' -Deadline $script:clock.AddSeconds(5) | Should -BeFalse
            Should -Invoke Get-M365BrowserTargetList -Times 1 -Exactly
        }

        It 'rejects <Case> before sending the sign-in address' -ForEach @(
            @{ Case = 'a remote host'; Endpoint = 'ws://example.invalid:1234/devtools/browser/test' }
            @{ Case = 'a different port'; Endpoint = 'ws://127.0.0.1:4321/devtools/browser/test' }
            @{ Case = 'a page endpoint'; Endpoint = 'ws://127.0.0.1:1234/devtools/page/test' }
            @{ Case = 'an endpoint with user information'; Endpoint = 'ws://private-marker@localhost:1234/devtools/browser/test' }
        ) {
            Mock Get-M365BrowserCdpVersion { @{ webSocketDebuggerUrl = $Endpoint } }
            Assert-BrowserSignInFailure -ExpectedMessage '*startup failed*'
            Should -Invoke Invoke-M365BrowserCdpCommand -Times 0
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1 -ParameterFilter { -not $BrowserWebSocketUrl }
        }

        It 'rejects a sign-in destination outside the approved origins' {
            Mock Get-M365BrowserInteractiveStartUrl { 'https://admin.cloud.microsoft.example.invalid/authorize?state=private-marker' }
            Assert-BrowserSignInFailure -ExpectedMessage '*sign-in address*'
            Should -Invoke Invoke-M365BrowserCdpCommand -Times 0
        }

        It 'redacts tab creation failures without falling back to another tab' {
            Mock Invoke-M365BrowserCdpCommand { throw 'private-marker' } -ParameterFilter { $Method -eq 'Target.createTarget' }
            Assert-BrowserSignInFailure -ExpectedMessage '*could not open the sign-in tab*'
            Should -Invoke Get-M365BrowserTargetList -Times 0
        }

        It 'reports a sanitized launch failure' {
            Mock Start-M365BrowserProcess { throw 'private launch details' }
            Assert-BrowserSignInFailure -ExpectedMessage '*launch failed*could not be started*'
        }

        It 'reports a lost browser connection rather than a sign-in timeout' {
            Mock Invoke-M365BrowserCdpCommand { throw 'private connection details' }
            Assert-BrowserSignInFailure -ExpectedMessage '*lost its browser connection*'
            Should -Invoke Invoke-M365BrowserCdpCommand -Times 3 -Exactly -ParameterFilter { $Method -ne 'Target.createTarget' }
        }

        It 'reports an invalid DevTools response as a startup failure' {
            Mock Get-M365BrowserCdpVersion { [pscustomobject]@{} }
            Assert-BrowserSignInFailure -ExpectedMessage '*startup failed*did not become ready*'
        }

        It 'reports an ordinary sign-in timeout when a fallback polling command succeeds' {
            Mock Invoke-M365BrowserCdpCommand { throw 'unsupported browser command' } -ParameterFilter {
                $Method -eq 'Network.getAllCookies'
            }
            Assert-BrowserSignInFailure -ExpectedMessage '*sign-in timed out*'
        }

        It 'returns the captured session after successful polling' {
            Mock New-M365BrowserPortalWebSession { [Microsoft.PowerShell.Commands.WebRequestSession]::new() }
            $result = Invoke-M365BrowserAuthentication -TimeoutSeconds 30
            $result.PortalWebSession | Should -Not -BeNullOrEmpty
        }
    }
}
