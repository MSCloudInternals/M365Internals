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
    $profileConfiguration = Resolve-M365BrowserProfileConfiguration -Sso -ProfilePath $ProfilePath -ResetProfile:$ResetProfile -PrivateSession:$PrivateSession
    $resolvedProfilePath = $profileConfiguration.ProfilePath
    $browserProcess = $null
    $browserWebSocketUrl = $null

    try {
        Initialize-M365BrowserProfile -Sso -ProfilePath $resolvedProfilePath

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
        $arguments = Get-M365BrowserLaunchArgumentList -Browser $browser -UsePrivateSession:$profileConfiguration.UsePrivateSession -DebugPort $debugPort -ProfileDirectory $resolvedProfilePath -StartUrl 'about:blank' -UserAgent $UserAgent -Sso -Visible:$Visible

        Write-Host "Launching $($browser.Name) for SSO sign-in..."
        if ($Visible) {
            Write-Host 'A browser window will open. Silent sign-in should occur automatically if the browser profile and device state allow it.'
        } else {
            Write-Host 'Attempting silent browser SSO in headless mode...'
        }

        $browserProcess = Start-M365BrowserProcess -Sso -BrowserPath $browser.Path -ArgumentList $arguments -Visible:$Visible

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
