function Get-M365SsoDefaultProfilePath {
    [CmdletBinding()]
    param()

    if ($IsWindows) {
        return Join-Path $env:LOCALAPPDATA 'M365Internals\SsoEdgeProfile'
    }

    if ($IsMacOS) {
        return Join-Path $HOME 'Library/Application Support/M365Internals/SsoBrowserProfile'
    }

    if ($IsLinux) {
        return Join-Path $HOME '.config/M365Internals/sso-browser-profile'
    }

    throw 'Connect-M365PortalBySSO is not supported on this operating system.'
}

function Reset-M365SsoProfileDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper called only for an explicit SSO profile reset.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath
    )

    try {
        $root = [IO.DirectoryInfo]::new($ProfilePath)
        # A link anywhere in the path could redirect removal outside the selected tree.
        for ($part = $root; $part; $part = $part.Parent) {
            if ($null -ne $part.LinkTarget) {
                throw [ArgumentException]::new()
            }
        }

        if (-not $root.Exists) {
            return
        }

        # Check Chromium's layout by metadata only. Never open browser state files.
        $state = [IO.FileInfo]::new([IO.Path]::Combine($ProfilePath, 'Local State'))
        $hasLocalState = $state.Exists -and $null -eq $state.LinkTarget
        $namedProfile = Get-M365BrowserProfileDirectoryName
        $empty = $true
        $verified = $false
        foreach ($candidate in $root.EnumerateFileSystemInfos()) {
            $empty = $false
            if (-not $hasLocalState) {
                break
            }
            if ($candidate.Name -cne $namedProfile -and $candidate.Name -cnotmatch '^(Default|Profile [0-9]+)$') {
                continue
            }
            if ($candidate -isnot [IO.DirectoryInfo] -or $null -ne $candidate.LinkTarget) {
                continue
            }
            $preferences = [IO.FileInfo]::new([IO.Path]::Combine($candidate.FullName, 'Preferences'))
            if ($preferences.Exists -and $null -eq $preferences.LinkTarget) {
                $verified = $true
                break
            }
        }
        if ($empty) {
            return
        }
        if (-not $verified) {
            throw [ArgumentException]::new()
        }
        Remove-Item -LiteralPath $ProfilePath -Recurse -Force -ErrorAction Stop -Verbose:$false -Debug:$false
    }
    catch {
        # Filesystem exceptions can contain the caller's full path.
        throw [System.Management.Automation.ErrorRecord]::new(
            [IO.IOException]::new('Cannot reset the SSO profile. Use an empty directory or a dedicated Chromium user data directory without symbolic links in its path.'),
            'M365SsoProfileResetFailed', 'InvalidOperation', $null
        )
    }
}

function Resolve-M365SsoProfileConfiguration {
    [CmdletBinding()]
    param(
        [string]$ProfilePath,
        [switch]$ResetProfile,
        [switch]$PrivateSession
    )

    if (-not $PrivateSession -and -not $ProfilePath) {
        $ProfilePath = Get-M365SsoDefaultProfilePath
    }
    if ($IsWindows -or $PrivateSession) {
        return Resolve-M365BrowserProfileConfiguration -ProfilePath $ProfilePath -ResetProfile:$ResetProfile -PrivateSession:$PrivateSession
    }

    # The interactive browser initializer migrates Default and rewrites Local State.
    # Leave Chromium in charge of the dedicated user data directory on macOS and Linux.
    try {
        $provider = $drive = $null
        $directory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $ProfilePath, [ref]$provider, [ref]$drive
        )
        if ($provider.Name -ne 'FileSystem' -or [string]::IsNullOrWhiteSpace($ProfilePath)) {
            throw [ArgumentException]::new()
        }
        $currentDirectory = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
        $directory = [IO.Path]::GetFullPath($directory.Replace('\', '/'), $currentDirectory)
        $directory = [IO.Path]::TrimEndingDirectorySeparator($directory)
        foreach ($protectedPath in @($HOME, $currentDirectory, [IO.Path]::GetTempPath())) {
            $protectedPath = [IO.Path]::TrimEndingDirectorySeparator($protectedPath)
            if ($directory -eq '/' -or $directory -eq $protectedPath -or $protectedPath.StartsWith("$directory/", [StringComparison]::OrdinalIgnoreCase)) {
                throw [ArgumentException]::new()
            }
        }
    }
    catch {
        throw [System.Management.Automation.ErrorRecord]::new(
            [ArgumentException]::new('Use -ProfilePath with a dedicated filesystem directory.'),
            'M365BrowserProfilePathInvalid', 'InvalidArgument', $null
        )
    }

    if ($ResetProfile) {
        Reset-M365SsoProfileDirectory -ProfilePath $directory
    }

    return [pscustomobject]@{
        ProfilePath          = $directory
        UsePrivateSession    = $false
        CleanupProfileOnExit = $false
    }
}

function Initialize-M365SsoProfile {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that prepares the dedicated SSO browser profile.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath
    )

    if (-not $IsWindows) {
        try {
            $null = [IO.Directory]::CreateDirectory($ProfilePath, [IO.UnixFileMode]'UserRead,UserWrite,UserExecute')
        } catch {
            throw 'Cannot prepare the SSO profile. Use a writable dedicated filesystem directory.'
        }
        return
    }

    if (-not (Test-Path -LiteralPath $ProfilePath)) {
        $null = New-Item -ItemType Directory -Path $ProfilePath -Force
    }

    $defaultProfilePath = Join-Path $ProfilePath 'Default'
    if (-not (Test-Path -LiteralPath $defaultProfilePath)) {
        $null = New-Item -ItemType Directory -Path $defaultProfilePath -Force
    }

    $preferencesPath = Join-Path $defaultProfilePath 'Preferences'
    $preferences = Read-M365BrowserJsonConfigurationFile -Path $preferencesPath
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('sync', 'requested') -Value $false
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('signin', 'allowed') -Value $true
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('browser', 'has_seen_welcome_page') -Value $true
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('profile', 'exit_type') -Value 'Normal'
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'restore_on_startup') -Value 5
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'startup_urls') -Value @()
    Write-M365BrowserJsonConfigurationFile -Path $preferencesPath -Configuration $preferences
}

function Get-M365SsoLaunchArgumentList {
    [OutputType([string[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath,

        [Parameter(Mandatory)]
        [int]$DebugPort,

        [Parameter(Mandatory)]
        [string]$StartUrl,

        [string]$PrivateModeArgument,

        [switch]$Visible,

        [string]$UserAgent
    )

    $arguments = @(
        "--remote-debugging-port=$DebugPort",
        "--user-data-dir=$ProfilePath",
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-default-apps'
    )

    if ($IsWindows) {
        $arguments += '--remote-allow-origins=*', '--disable-features=msEdgeSyncConsent,EdgeSync,msEdgeWelcomePage,msEdgeSidebarV2'
    }

    if (-not $Visible) {
        $arguments = @(
            '--headless=new',
            '--log-level=3',
            '--disable-gpu',
            '--disable-extensions',
            '--disable-sync',
            '--disable-background-networking',
            '--disable-component-update'
        ) + $arguments
    }

    if (-not [string]::IsNullOrWhiteSpace($PrivateModeArgument)) {
        $arguments = @($PrivateModeArgument) + $arguments
    }

    if ($UserAgent) {
        $arguments = @("--user-agent=$UserAgent") + $arguments
    }

    return [string[]]($arguments + @($StartUrl))
}

function Start-M365SsoBrowserProcess {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that launches the dedicated SSO browser process.')]
    [OutputType([System.Diagnostics.Process])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$BrowserPath,

        [Parameter(Mandatory)]
        [string[]]$ArgumentList,

        [switch]$Visible
    )

    $formattedArgumentList = Format-M365BrowserProcessArgumentList -Arguments $ArgumentList

    $options = @{}
    if (-not $IsWindows) {
        # Chromium prints its debugging endpoint to stderr even on successful startup.
        $options.RedirectStandardError = '/dev/null'
    } elseif (-not $Visible) {
        $options.WindowStyle = 'Hidden'
        $options.RedirectStandardError = 'NUL'
    }

    try {
        return Start-Process -FilePath $BrowserPath -ArgumentList $formattedArgumentList -PassThru -ErrorAction Stop @options
    } catch {
        throw 'SSO browser launch failed. Check the browser installation and retry.'
    }
}

function Invoke-M365SsoAuthentication {
    <#
    .SYNOPSIS
        Performs browser-based SSO authentication and returns Microsoft 365 admin portal authentication artifacts.

    .DESCRIPTION
        Starts a dedicated browser profile, lets the operating system and browser perform silent
        sign-in when possible, and extracts admin portal cookies through the browser DevTools
        protocol. Windows can use native device sign-in. Linux and macOS rely on existing
        sign-in state in the dedicated Chromium user data directory.

    .PARAMETER TenantId
        Optional tenant ID (GUID) used to scope the Entra sign-in bootstrap.

    .PARAMETER Visible
        Shows the browser window instead of using a headless launch.

    .PARAMETER TimeoutSeconds
        Maximum time to wait for browser sign-in and cookie capture.

    .PARAMETER BrowserPath
        Optional browser executable path or command name.

    .PARAMETER ProfilePath
        Optional persistent browser profile path used for SSO.

    .PARAMETER ResetProfile
        Clears the selected SSO browser profile before launching the sign-in flow.

    .PARAMETER PrivateSession
        Uses a temporary isolated browser profile for the SSO attempt.

    .PARAMETER UserAgent
        Optional User-Agent override for the launched browser.

    .OUTPUTS
        PSCustomObject containing browser authentication artifacts.

    .EXAMPLE
        Invoke-M365SsoAuthentication

        Attempts silent browser SSO using the default dedicated profile and returns the captured
        admin portal authentication artifacts.

    .EXAMPLE
        Invoke-M365SsoAuthentication -Visible

        Shows the browser window while the SSO flow completes.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    param(
        [ValidatePattern('^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')]
        [string]$TenantId,

        [switch]$Visible,

        [ValidateRange(30, 1800)]
        [int]$TimeoutSeconds = 180,

        [string]$BrowserPath,

        [string]$ProfilePath,

        [switch]$ResetProfile,

        [switch]$PrivateSession,

        [string]$UserAgent
    )

    if (-not ($IsWindows -or $IsMacOS -or $IsLinux)) {
        throw 'Connect-M365PortalBySSO is not supported on this operating system.'
    }

    $browser = Resolve-M365BrowserPath -BrowserPath $BrowserPath
    $profileConfiguration = Resolve-M365SsoProfileConfiguration -ProfilePath $ProfilePath -ResetProfile:$ResetProfile -PrivateSession:$PrivateSession
    $resolvedProfilePath = $profileConfiguration.ProfilePath
    $browserProcess = $null
    $browserWebSocketUrl = $null

    try {
        Initialize-M365SsoProfile -ProfilePath $resolvedProfilePath

        $debugPort = Get-M365BrowserFreeTcpPort
        $startUrl = if ($TenantId) {
            $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            if ($UserAgent) {
                $session.UserAgent = $UserAgent
            }
            (Get-M365AdminLoginState -WebSession $session -TenantId $TenantId -UserAgent $UserAgent).LoginUrl
        } else {
            'https://admin.cloud.microsoft/'
        }
        $privateModeArgument = if ($profileConfiguration.UsePrivateSession) { Get-M365BrowserPrivateModeArgument -Browser $browser } else { $null }
        $arguments = Get-M365SsoLaunchArgumentList -ProfilePath $resolvedProfilePath -DebugPort $debugPort -StartUrl $startUrl -PrivateModeArgument $privateModeArgument -Visible:$Visible -UserAgent $UserAgent

        Write-Host "Launching $($browser.Name) for SSO sign-in..."
        if ($Visible) {
            Write-Host 'A browser window will open. Silent sign-in should occur automatically if the browser profile and device state allow it.'
        } else {
            Write-Host 'Attempting silent browser SSO in headless mode...'
        }

        $browserProcess = Start-M365SsoBrowserProcess -BrowserPath $browser.Path -ArgumentList $arguments -Visible:$Visible

        $versionInfo = Get-M365BrowserCdpVersion -Port $debugPort -TimeoutSeconds 20 -Process $browserProcess
        $browserWebSocketUrl = $versionInfo.webSocketDebuggerUrl
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $estsAuthCookieValue = $null
        $portalWebSession = $null
        $firstEstsCookieObservedAt = $null
        $lastObservedTargetDescription = $null

        do {
            Start-Sleep -Seconds 2

            if ($browserProcess) {
                $browserProcess.Refresh()
                if ($browserProcess.HasExited) {
                    if ($portalWebSession -or $estsAuthCookieValue) {
                        break
                    }

                    if ($Visible) {
                        $message = 'The browser window closed before SSO authentication completed.'
                        if ($lastObservedTargetDescription) {
                            $message += " Last observed browser page: $lastObservedTargetDescription"
                        }

                        throw $message
                    }

                    $message = 'The browser exited before SSO authentication completed. Retry with -Visible to observe the flow on this device.'
                    if ($lastObservedTargetDescription) {
                        $message += " Last observed browser page: $lastObservedTargetDescription"
                    }

                    throw $message
                }
            }

            try {
                $targetContext = Get-M365BrowserPreferredTargetContext -Port $debugPort -FallbackWebSocketUrl $browserWebSocketUrl
                $browserWebSocketUrl = $targetContext.WebSocketUrl
                $currentTargetDescription = $targetContext.Description
                if ($currentTargetDescription -and $currentTargetDescription -ne $lastObservedTargetDescription) {
                    $lastObservedTargetDescription = $currentTargetDescription
                    Write-Verbose "Observed browser page: $currentTargetDescription"
                }

                $cookies = @(Get-M365BrowserCookieJar -WebSocketUrl $browserWebSocketUrl)
            } catch {
                Write-Verbose "Cookie polling failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                continue
            }

            $currentEstsCookie = Get-M365BestBrowserEstsCookie -Cookies $cookies
            if ($currentEstsCookie) {
                $estsAuthCookieValue = $currentEstsCookie.value
                if (-not $firstEstsCookieObservedAt) {
                    $firstEstsCookieObservedAt = Get-Date
                    Write-Verbose 'Captured ESTS authentication cookie. Waiting briefly for the admin portal cookie set to appear before falling back to ESTS bootstrap.'
                }
            }

            $portalWebSession = New-M365BrowserPortalWebSession -Cookies $cookies -UserAgent $UserAgent

            if (Test-M365BrowserAuthenticationCompletion -PortalWebSession $portalWebSession -EstsCookie $currentEstsCookie -FirstEstsCookieObservedAt $firstEstsCookieObservedAt -Deadline $deadline) {
                break
            }
        } while ((Get-Date) -lt $deadline)

        if (-not $portalWebSession -and -not $estsAuthCookieValue) {
            $message = 'SSO authentication did not produce admin portal or ESTS cookies before the timeout expired.'
            if (-not $IsWindows -and -not $Visible) {
                $message += ' Retry with -Visible to sign in using a dedicated Chromium profile.'
            }
            if ($lastObservedTargetDescription) {
                $message += " Last observed browser page: $lastObservedTargetDescription"
            }

            throw $message
        }

        return [pscustomobject]@{
            EstsAuthCookieValue = $estsAuthCookieValue
            PortalWebSession    = $portalWebSession
            TenantId            = $TenantId
            ProfilePath         = $resolvedProfilePath
            RetainedProfilePath = if (-not $profileConfiguration.CleanupProfileOnExit) { $resolvedProfilePath }
        }
    } finally {
        if ($browserProcess) {
            Stop-M365BrowserProcess -Process $browserProcess -BrowserWebSocketUrl $browserWebSocketUrl
            Remove-M365BrowserProcessRedirectFiles -Process $browserProcess
        }

        if ($profileConfiguration.CleanupProfileOnExit) {
            Start-Sleep -Milliseconds 500
            Remove-Item -LiteralPath $resolvedProfilePath -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
