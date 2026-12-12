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
            Mock Get-M365BrowserCdpVersion { @{ webSocketDebuggerUrl = 'ws://localhost/browser' } }
            Mock Get-M365BrowserTargetList {
                @{ type = 'page'; url = 'https://admin.cloud.microsoft/private-marker?code=query-marker'; webSocketDebuggerUrl = 'ws://localhost/page' }
            }
            Mock Get-M365BrowserCookieJar { @{ value = 'artifact-marker' } }
            Mock Get-M365BestBrowserEstsCookie { $Cookies[0] }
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
            $script:launch.ArgumentList[-1] | Should -Be "https://login.microsoftonline.com/$script:tenant/authorize?state=login-marker"
            Should -Invoke Connect-M365AuthArtifactSet -Exactly -Times 1 -ParameterFilter {
                $TenantId -eq $script:tenant -and $AuthFlow -eq 'SSO' -and $ConnectionPreference -eq 'PreferPortal' -and
                $PortalWebSession -and $EstsAuthCookieValue -eq 'artifact-marker' -and $RetainedProfilePath -eq $script:profileRoot -and $SkipValidation
            }
            Should -Invoke Stop-M365BrowserProcess -Exactly -Times 1
        }

        It 'uses the dedicated default headlessly without a tenant override' {
            Mock Get-M365SsoDefaultProfilePath { $script:profileRoot }
            Connect-M365Portal -SSO -BrowserPath $script:browserFile -SkipValidation | Should -Be 'connected'
            $script:launch.ArgumentList | Should -Contain '--headless=new'
            $script:launch.ArgumentList | Should -Contain '--remote-debugging-port=9333'
            $script:launch.ArgumentList | Should -Contain ('--user-data-dir="{0}"' -f $script:profileRoot)
            $script:launch.ArgumentList[-1] | Should -Be 'https://admin.cloud.microsoft/'
            if ($IsWindows) {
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

        It 'resets only the explicit literal directory' -Skip:$IsWindows {
            $literal = Join-Path $TestDrive 'profile[1]'
            $sibling = Join-Path $TestDrive 'profile1'
            $null = [IO.Directory]::CreateDirectory($literal)
            $null = [IO.Directory]::CreateDirectory($sibling)
            $marker = Join-Path $literal 'marker'
            [IO.File]::WriteAllText($marker, 'offline')
            Connect-M365Portal -SSO -BrowserPath $script:browserFile -ProfilePath $literal -ResetProfile -SkipValidation | Should -Be 'connected'
            Test-Path -LiteralPath $marker | Should -BeFalse
            Test-Path -LiteralPath $literal -PathType Container | Should -BeTrue
            Test-Path -LiteralPath $sibling | Should -BeTrue
        }

        It 'times out without disclosing the page or deleting the persistent profile' -Skip:$IsWindows {
            $script:now = [datetime]'2026-01-01'
            Mock Get-Date {
                $script:now = $script:now.AddSeconds(31)
                $script:now
            }
            Mock Get-M365BestBrowserEstsCookie {}
            Mock New-M365BrowserPortalWebSession {}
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

        It 'rejects a reset of a parent of the working directory' -Skip:$IsWindows {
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
