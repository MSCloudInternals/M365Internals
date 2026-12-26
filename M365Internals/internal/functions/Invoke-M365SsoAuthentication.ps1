function Get-M365SsoDefaultProfilePath {
    <#
    .SYNOPSIS
        Determines the platform default for the dedicated SSO profile.

    .DESCRIPTION
        Returns a directory path string without creating the directory.
        Unsupported operating systems raise an error.

    .EXAMPLE
        Get-Command -Name Get-M365SsoDefaultProfilePath -Syntax
    #>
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

function Resolve-M365SsoProfileConfiguration {
    <#
    .SYNOPSIS
        Resolves the SSO profile path and cleanup policy.

    .DESCRIPTION
        Applies the SSO default for persistent profiles and delegates profile
        preparation to the shared resolver. Returns a PSCustomObject with
        ProfilePath, UsePrivateSession, and CleanupProfileOnExit.

    .PARAMETER ProfilePath
        Optional directory path string for a persistent profile.

    .PARAMETER ResetProfile
        Switch requesting a reset of the persistent profile directory.

    .PARAMETER PrivateSession
        Switch requesting a temporary profile. Incompatible with ProfilePath.

    .EXAMPLE
        Get-Command -Name Resolve-M365SsoProfileConfiguration -Syntax
    #>
    [CmdletBinding()]
    param(
        [string]$ProfilePath,
        [switch]$ResetProfile,
        [switch]$PrivateSession
    )

    if (-not $PrivateSession -and -not $ProfilePath) {
        $ProfilePath = Get-M365SsoDefaultProfilePath
    }
    return Resolve-M365BrowserProfileConfiguration -Sso -ProfilePath $ProfilePath -ResetProfile:$ResetProfile -PrivateSession:$PrivateSession
}

function Initialize-M365SsoProfile {
    <#
    .SYNOPSIS
        Prepares the dedicated SSO profile directory.

    .DESCRIPTION
        Creates missing directories and updates browser preferences on Windows.
        On other platforms, new profile directories use owner-only permissions.
        Produces no pipeline output.

    .PARAMETER ProfilePath
        Resolved filesystem path string for the dedicated profile.

    .EXAMPLE
        Get-Command -Name Initialize-M365SsoProfile -Syntax
    #>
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
    <#
    .SYNOPSIS
        Builds the ordered browser arguments for an SSO profile.

    .DESCRIPTION
        Emits individual argument strings with the start URL last. The process
        launcher handles quoting.

    .PARAMETER ProfilePath
        Directory path string for the browser profile.

    .PARAMETER DebugPort
        Integer port number assigned by the caller.

    .PARAMETER StartUrl
        Initial page URL as a string.

    .PARAMETER PrivateModeArgument
        Optional browser-specific argument string for private mode.

    .PARAMETER Visible
        Switch that omits headless mode arguments.

    .PARAMETER UserAgent
        Optional user agent string override.

    .EXAMPLE
        Get-Command -Name Get-M365SsoLaunchArgumentList -Syntax
    #>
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
    <#
    .SYNOPSIS
        Starts the dedicated browser process for SSO.

    .DESCRIPTION
        Formats arguments for the platform and returns a System.Diagnostics.Process
        object. Launch failures raise a generic error without the argument list.

    .PARAMETER BrowserPath
        Path string for the browser executable.

    .PARAMETER ArgumentList
        Ordered string array of individual browser arguments.

    .PARAMETER Visible
        Switch that suppresses the hidden window setting on Windows.

    .EXAMPLE
        Get-Command -Name Start-M365SsoBrowserProcess -Syntax
    #>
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
        $arguments = Get-M365SsoLaunchArgumentList -ProfilePath $resolvedProfilePath -DebugPort $debugPort -StartUrl 'about:blank' -PrivateModeArgument $privateModeArgument -Visible:$Visible -UserAgent $UserAgent

        Write-Host "Launching $($browser.Name) for SSO sign-in..."
        if ($Visible) {
            Write-Host 'A browser window will open. Silent sign-in should occur automatically if the browser profile and device state allow it.'
        } else {
            Write-Host 'Attempting silent browser SSO in headless mode...'
        }

        $browserProcess = Start-M365SsoBrowserProcess -BrowserPath $browser.Path -ArgumentList $arguments -Visible:$Visible

        $versionInfo = Get-M365BrowserCdpVersion -Port $debugPort -TimeoutSeconds 20 -Process $browserProcess
        $browserWebSocketUrl = Get-M365BrowserDebuggerUrl -Port $debugPort -WebSocketUrl $versionInfo.webSocketDebuggerUrl
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $portalWebSession = $null
        $lastPollFailed = $false
        $lastObservedTargetDescription = $null
        $signInTargetId = Open-M365BrowserSignInTab -BrowserWebSocketUrl $browserWebSocketUrl -StartUrl $startUrl

        do {
            Start-Sleep -Seconds 2
            if ((Get-Date) -ge $deadline) { break }

            if ($browserProcess) {
                $browserProcess.Refresh()
                if ($browserProcess.HasExited) {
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
                $targetContext = Get-M365BrowserPreferredTargetContext -Port $debugPort -TargetId $signInTargetId
                $lastPollFailed = $false
                $currentTargetDescription = $targetContext.Description
                if ($currentTargetDescription -and $currentTargetDescription -ne $lastObservedTargetDescription) {
                    $lastObservedTargetDescription = $currentTargetDescription
                    Write-Verbose "Observed browser page: $currentTargetDescription"
                }

                if (-not $targetContext.IsAdminApplication) { continue }
                if ((Get-Date) -ge $deadline) { break }
                $cookies = @(Get-M365BrowserCookieJar -WebSocketUrl $targetContext.WebSocketUrl)
            } catch {
                $lastPollFailed = $true
                Write-Verbose "Cookie polling failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
                continue
            }

            if ((Get-Date) -ge $deadline) { break }
            $candidate = New-M365BrowserPortalWebSession -Cookies $cookies -UserAgent $UserAgent
            if ($candidate -and (Test-M365BrowserSignInCompletion -Port $debugPort -TargetId $signInTargetId -Deadline $deadline)) {
                $portalWebSession = $candidate
                break
            }
        } while ((Get-Date) -lt $deadline)

        if (-not $portalWebSession) {
            if ($lastPollFailed) {
                throw 'SSO lost its browser connection before completion. Check that the browser is running and retry.'
            }
            throw (Get-M365BrowserSignInTimeoutError -Sso -Visible:$Visible)
        }

        return [pscustomobject]@{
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
