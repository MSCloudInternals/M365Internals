function Resolve-M365BrowserPathFromCandidateSet {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Candidates
    )

    foreach ($candidate in $Candidates) {
        if ($candidate.CommandName) {
            $command = Get-Command $candidate.CommandName -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($command) {
                return [pscustomobject]@{
                    Path = $command.Source
                    Name = $candidate.Name
                }
            }
        }

        if ($candidate.FilePath -and (Test-Path -LiteralPath $candidate.FilePath)) {
            return [pscustomobject]@{
                Path = $candidate.FilePath
                Name = $candidate.Name
            }
        }
    }

    return $null
}

function Resolve-M365WindowsBrowserPath {
    [CmdletBinding()]
    param()

    $match = Resolve-M365BrowserPathFromCandidateSet -Candidates @(
        [pscustomobject]@{ Name = 'Microsoft Edge'; CommandName = 'msedge.exe' }
        [pscustomobject]@{ Name = 'Google Chrome'; CommandName = 'chrome.exe' }
        [pscustomobject]@{ Name = 'Brave Browser'; CommandName = 'brave.exe' }
        [pscustomobject]@{ Name = 'Chromium'; CommandName = 'chromium.exe' }
        [pscustomobject]@{ Name = 'Microsoft Edge'; FilePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' }
        [pscustomobject]@{ Name = 'Microsoft Edge'; FilePath = 'C:\Program Files\Microsoft\Edge\Application\msedge.exe' }
        [pscustomobject]@{ Name = 'Google Chrome'; FilePath = 'C:\Program Files\Google\Chrome\Application\chrome.exe' }
        [pscustomobject]@{ Name = 'Google Chrome'; FilePath = 'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe' }
        [pscustomobject]@{ Name = 'Brave Browser'; FilePath = 'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe' }
        [pscustomobject]@{ Name = 'Brave Browser'; FilePath = 'C:\Program Files (x86)\BraveSoftware\Brave-Browser\Application\brave.exe' }
    )

    if ($match) {
        return $match
    }

    throw 'No supported Chromium-based browser was found on Windows. Install Microsoft Edge, Google Chrome, Brave, or specify -BrowserPath.'
}

function Get-M365MacOSBrowserCandidateSet {
    [OutputType([object[]])]
    [CmdletBinding()]
    param()

    $candidateSet = @(
        [pscustomobject]@{ Name = 'Microsoft Edge'; CommandName = 'msedge' }
        [pscustomobject]@{ Name = 'Google Chrome'; CommandName = 'google-chrome' }
        [pscustomobject]@{ Name = 'Brave Browser'; CommandName = 'brave-browser' }
        [pscustomobject]@{ Name = 'Brave Browser'; CommandName = 'brave' }
        [pscustomobject]@{ Name = 'Chromium'; CommandName = 'chromium' }
    )

    foreach ($applicationRoot in @('/Applications', (Join-Path $HOME 'Applications'))) {
        $candidateSet += @(
            [pscustomobject]@{ Name = 'Microsoft Edge'; FilePath = (Join-Path $applicationRoot 'Microsoft Edge.app/Contents/MacOS/Microsoft Edge') }
            [pscustomobject]@{ Name = 'Google Chrome'; FilePath = (Join-Path $applicationRoot 'Google Chrome.app/Contents/MacOS/Google Chrome') }
            [pscustomobject]@{ Name = 'Brave Browser'; FilePath = (Join-Path $applicationRoot 'Brave Browser.app/Contents/MacOS/Brave Browser') }
            [pscustomobject]@{ Name = 'Chromium'; FilePath = (Join-Path $applicationRoot 'Chromium.app/Contents/MacOS/Chromium') }
        )
    }

    return $candidateSet
}

function Resolve-M365MacOSBrowserPath {
    [CmdletBinding()]
    param()

    $match = Resolve-M365BrowserPathFromCandidateSet -Candidates (Get-M365MacOSBrowserCandidateSet)

    if ($match) {
        return $match
    }

    throw 'No supported Chromium-based browser was found on macOS. Install Microsoft Edge, Google Chrome, Brave, Chromium, or specify -BrowserPath.'
}

function Resolve-M365MacOSAppBundleExecutablePath {
    [OutputType([pscustomobject])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$BundlePath
    )

    $resolvedBundlePath = (Resolve-Path -LiteralPath $BundlePath).ProviderPath
    $bundleName = [System.IO.Path]::GetFileNameWithoutExtension($resolvedBundlePath)
    $macOsPath = Join-Path $resolvedBundlePath 'Contents/MacOS'

    if (-not (Test-Path -LiteralPath $macOsPath -PathType Container)) {
        throw "Browser application bundle '$BundlePath' does not contain a Contents/MacOS executable directory."
    }

    $candidateExecutables = @(Get-ChildItem -LiteralPath $macOsPath -File -ErrorAction Stop)
    if (-not $candidateExecutables) {
        throw "Browser application bundle '$BundlePath' does not contain an executable in Contents/MacOS."
    }

    $preferredExecutable = @(
        $candidateExecutables | Where-Object { $_.Name -eq $bundleName }
        $candidateExecutables
    ) | Where-Object { $_ } | Select-Object -First 1

    return [pscustomobject]@{
        Path = $preferredExecutable.FullName
        Name = $preferredExecutable.Name
    }
}

function Resolve-M365LinuxBrowserPath {
    [CmdletBinding()]
    param()

    $match = Resolve-M365BrowserPathFromCandidateSet -Candidates @(
        [pscustomobject]@{ Name = 'Microsoft Edge'; CommandName = 'microsoft-edge' }
        [pscustomobject]@{ Name = 'Microsoft Edge'; CommandName = 'microsoft-edge-stable' }
        [pscustomobject]@{ Name = 'Google Chrome'; CommandName = 'google-chrome' }
        [pscustomobject]@{ Name = 'Google Chrome'; CommandName = 'google-chrome-stable' }
        [pscustomobject]@{ Name = 'Brave Browser'; CommandName = 'brave-browser' }
        [pscustomobject]@{ Name = 'Chromium'; CommandName = 'chromium' }
        [pscustomobject]@{ Name = 'Chromium'; CommandName = 'chromium-browser' }
        [pscustomobject]@{ Name = 'Microsoft Edge'; FilePath = '/usr/bin/microsoft-edge' }
        [pscustomobject]@{ Name = 'Microsoft Edge'; FilePath = '/usr/bin/microsoft-edge-stable' }
        [pscustomobject]@{ Name = 'Google Chrome'; FilePath = '/usr/bin/google-chrome' }
        [pscustomobject]@{ Name = 'Google Chrome'; FilePath = '/usr/bin/google-chrome-stable' }
        [pscustomobject]@{ Name = 'Brave Browser'; FilePath = '/usr/bin/brave-browser' }
        [pscustomobject]@{ Name = 'Chromium'; FilePath = '/usr/bin/chromium' }
        [pscustomobject]@{ Name = 'Chromium'; FilePath = '/usr/bin/chromium-browser' }
    )

    if ($match) {
        return $match
    }

    throw 'No supported Chromium-based browser was found on Linux. Install Microsoft Edge, Google Chrome, Brave, Chromium, or specify -BrowserPath.'
}

function Resolve-M365BrowserPath {
    [CmdletBinding()]
    param(
        [string]$BrowserPath
    )

    if ($BrowserPath) {
        if ($IsMacOS -and $BrowserPath -like '*.app' -and (Test-Path -LiteralPath $BrowserPath -PathType Container)) {
            return Resolve-M365MacOSAppBundleExecutablePath -BundlePath $BrowserPath
        }

        if (Test-Path -LiteralPath $BrowserPath -PathType Leaf) {
            return [pscustomobject]@{
                Path = (Resolve-Path -LiteralPath $BrowserPath).ProviderPath
                Name = [System.IO.Path]::GetFileNameWithoutExtension($BrowserPath)
            }
        }

        $command = Get-Command $BrowserPath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) {
            return [pscustomobject]@{
                Path = $command.Source
                Name = $command.Name
            }
        }

        throw "Browser executable '$BrowserPath' was not found. Specify a valid path or command name."
    }

    if ($IsWindows) {
        return Resolve-M365WindowsBrowserPath
    }

    if ($IsMacOS) {
        return Resolve-M365MacOSBrowserPath
    }

    if ($IsLinux) {
        return Resolve-M365LinuxBrowserPath
    }

    throw 'Connect-M365Portal -Browser is not supported on this operating system.'
}

function Get-M365BrowserDefaultProfilePath {
    [CmdletBinding()]
    param()

    if ($IsWindows) {
        return Join-Path $env:LOCALAPPDATA 'M365Internals\BrowserProfile'
    }

    if ($IsMacOS) {
        return Join-Path $HOME 'Library/Application Support/M365Internals/BrowserProfile'
    }

    if ($IsLinux) {
        return Join-Path $HOME '.config/M365Internals/browser-profile'
    }

    throw 'Connect-M365Portal -Browser is not supported on this operating system.'
}

function Get-M365BrowserProfileDirectoryName {
    [OutputType([string])]
    [CmdletBinding()]
    param()

    return 'M365Internals'
}

function Get-M365BrowserNamedProfilePath {
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$UserDataDirectory
    )

    return Join-Path $UserDataDirectory (Get-M365BrowserProfileDirectoryName)
}

function ConvertTo-M365BrowserJsonConfigurationObject {
    [OutputType([object], [hashtable], [object[]])]
    [CmdletBinding()]
    param(
        $InputObject
    )

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        $result = @{}
        foreach ($key in $InputObject.Keys) {
            $result[$key] = ConvertTo-M365BrowserJsonConfigurationObject -InputObject $InputObject[$key]
        }

        return $result
    }

    if ($InputObject -is [System.Collections.IEnumerable] -and $InputObject -isnot [string]) {
        return @(
            foreach ($item in $InputObject) {
                ConvertTo-M365BrowserJsonConfigurationObject -InputObject $item
            }
        )
    }

    if ($InputObject.PSObject -and $InputObject.PSObject.Properties.Count -gt 0 -and $InputObject -isnot [string]) {
        $result = @{}
        foreach ($property in $InputObject.PSObject.Properties) {
            $result[$property.Name] = ConvertTo-M365BrowserJsonConfigurationObject -InputObject $property.Value
        }

        return $result
    }

    return $InputObject
}

function Read-M365BrowserJsonConfigurationFile {
    [OutputType([hashtable])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return @{}
    }

    $content = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($content)) {
        return @{}
    }

    return [hashtable](ConvertTo-M365BrowserJsonConfigurationObject -InputObject ($content | ConvertFrom-Json -Depth 100))
}

function Set-M365BrowserJsonConfigurationValue {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that mutates an in-memory browser configuration object before serialization.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Configuration,

        [Parameter(Mandatory)]
        [string[]]$Path,

        $Value
    )

    $current = $Configuration
    for ($index = 0; $index -lt ($Path.Count - 1); $index++) {
        $pathSegment = $Path[$index]

        if (-not $current.Contains($pathSegment) -or $null -eq $current[$pathSegment] -or $current[$pathSegment] -isnot [System.Collections.IDictionary]) {
            $current[$pathSegment] = @{}
        }

        $current = [System.Collections.IDictionary]$current[$pathSegment]
    }

    $current[$Path[-1]] = $Value
}

function Write-M365BrowserJsonConfigurationFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Configuration
    )

    $parentPath = Split-Path -Path $Path -Parent
    if ($parentPath -and -not (Test-Path -LiteralPath $parentPath -PathType Container)) {
        $null = New-Item -ItemType Directory -Path $parentPath -Force
    }

    $Configuration | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $Path -Encoding UTF8
}

function Initialize-M365BrowserProfile {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that prepares the dedicated browser profile.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath
    )

    if (-not (Test-Path -LiteralPath $ProfilePath)) {
        $null = New-Item -ItemType Directory -Path $ProfilePath -Force
    }

    $legacyDefaultProfilePath = Join-Path $ProfilePath 'Default'
    $namedProfilePath = Get-M365BrowserNamedProfilePath -UserDataDirectory $ProfilePath
    if (-not (Test-Path -LiteralPath $namedProfilePath -PathType Container)) {
        if (Test-Path -LiteralPath $legacyDefaultProfilePath -PathType Container) {
            Move-Item -LiteralPath $legacyDefaultProfilePath -Destination $namedProfilePath -Force
        }
        else {
            $null = New-Item -ItemType Directory -Path $namedProfilePath -Force
        }
    }

    $profileDirectoryName = Get-M365BrowserProfileDirectoryName
    $localStatePath = Join-Path $ProfilePath 'Local State'
    $localState = Read-M365BrowserJsonConfigurationFile -Path $localStatePath
    Set-M365BrowserJsonConfigurationValue -Configuration $localState -Path @('profile', 'last_used') -Value $profileDirectoryName
    Write-M365BrowserJsonConfigurationFile -Path $localStatePath -Configuration $localState

    $preferencesPath = Join-Path $namedProfilePath 'Preferences'
    $preferences = Read-M365BrowserJsonConfigurationFile -Path $preferencesPath
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('sync', 'requested') -Value $false
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('signin', 'allowed') -Value $true
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('browser', 'has_seen_welcome_page') -Value $true
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('profile', 'name') -Value $profileDirectoryName
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('profile', 'exit_type') -Value 'Normal'
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'restore_on_startup') -Value 5
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'startup_urls') -Value @()
    Write-M365BrowserJsonConfigurationFile -Path $preferencesPath -Configuration $preferences
}

function Reset-M365BrowserProfileDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper called only for an explicit browser profile reset.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath,

        [switch]$Sso
    )

    try {
        $root = [IO.DirectoryInfo]::new($ProfilePath)
        # A link anywhere in the path could redirect removal outside the selected tree.
        for ($part = $root; $part; $part = $part.Parent) {
            if ($null -ne $part.LinkTarget -or ($part.Exists -and ($part.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
                throw [ArgumentException]::new()
            }
        }

        if (-not $root.Exists) {
            if ([IO.File]::Exists($ProfilePath)) {
                throw [ArgumentException]::new()
            }
            return
        }

        # Check Chromium's layout by metadata only. Never open browser state files.
        $state = [IO.FileInfo]::new([IO.Path]::Combine($ProfilePath, 'Local State'))
        $hasLocalState = $state.Exists -and -not ($state.Attributes -band [IO.FileAttributes]::ReparsePoint)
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
            if ($candidate -isnot [IO.DirectoryInfo] -or ($candidate.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                continue
            }
            $preferences = [IO.FileInfo]::new([IO.Path]::Combine($candidate.FullName, 'Preferences'))
            if ($preferences.Exists -and -not ($preferences.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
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
        $errorId = if ($Sso) { 'M365SsoProfileResetFailed' } else { 'M365BrowserProfileResetFailed' }
        throw [System.Management.Automation.ErrorRecord]::new(
            [IO.IOException]::new('Cannot reset the browser profile. Use an empty directory or a dedicated Chromium user data directory without symbolic links in its path.'),
            $errorId, 'InvalidOperation', $null
        )
    }
}

function Resolve-M365BrowserProfileConfiguration {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that prepares browser profile state.')]
    [CmdletBinding()]
    param(
        [string]$ProfilePath,

        [switch]$ResetProfile,

        [switch]$PrivateSession,

        [switch]$Sso
    )

    if ($PrivateSession -and $ProfilePath) {
        throw 'Do not combine -PrivateSession with -ProfilePath. Private session uses a temporary profile automatically.'
    }

    if ($PrivateSession) {
        $temporaryProfilePath = Join-Path ([System.IO.Path]::GetTempPath()) ('m365-browser-signin-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $temporaryProfilePath -Force

        return [pscustomobject]@{
            ProfilePath          = $temporaryProfilePath
            UsePrivateSession    = $true
            CleanupProfileOnExit = $true
        }
    }

    if (-not $ProfilePath) {
        $ProfilePath = Get-M365BrowserDefaultProfilePath
    }
    try {
        $provider = $drive = $null
        $directory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $ProfilePath, [ref]$provider, [ref]$drive
        )
        if ($provider.Name -ne 'FileSystem' -or [string]::IsNullOrWhiteSpace($ProfilePath) -or [string]::IsNullOrEmpty($directory)) {
            throw [ArgumentException]::new()
        }
        # Validate and delete the same absolute, native filesystem path.
        $separator = [IO.Path]::DirectorySeparatorChar
        $directory = $directory.Replace([char]'\', $separator).Replace([char]'/', $separator)
        $currentDirectory = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
        $resolvedProfilePath = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($directory, $currentDirectory))
        if ($ResetProfile -or ($Sso -and -not $IsWindows)) {
            if ($resolvedProfilePath -eq [IO.Path]::GetPathRoot($resolvedProfilePath)) {
                throw [ArgumentException]::new()
            }
            foreach ($protectedPath in @($HOME, $currentDirectory, [IO.Path]::GetTempPath())) {
                $protectedPath = [IO.Path]::TrimEndingDirectorySeparator($protectedPath)
                if ($resolvedProfilePath -eq $protectedPath -or $protectedPath.StartsWith("$resolvedProfilePath$separator", [StringComparison]::OrdinalIgnoreCase)) {
                    throw [ArgumentException]::new()
                }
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
        Reset-M365BrowserProfileDirectory -ProfilePath $resolvedProfilePath -Sso:$Sso
    }

    # Unix SSO reuses Chromium state in place. Other flows migrate Default to the named profile.
    if (-not $Sso -or $IsWindows) {
        Initialize-M365BrowserProfile -ProfilePath $resolvedProfilePath
    }

    return [pscustomobject]@{
        ProfilePath          = $resolvedProfilePath
        UsePrivateSession    = $false
        CleanupProfileOnExit = $false
    }
}

function Get-M365BrowserInteractiveStartUrl {
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [string]$Username,

        [string]$TenantId,

        [string]$UserAgent
    )

    $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
    if ($UserAgent) {
        $session.UserAgent = $UserAgent
    }

    $loginUrl = (Get-M365AdminLoginState -WebSession $session -Username $Username -TenantId $TenantId -UserAgent $UserAgent).LoginUrl
    if ($loginUrl -notmatch '(?:\?|&)prompt=') {
        $separator = if ($loginUrl -match '\?') { '&' } else { '?' }
        $prompt = if ($Username) { 'login' } else { 'select_account' }
        $loginUrl = $loginUrl + $separator + "prompt=$prompt"
    }

    return $loginUrl
}

function Get-M365BrowserPrivateModeArgument {
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Browser
    )

    $browserName = [string]$Browser.Name
    $browserPath = [string]$Browser.Path

    if ($browserName -like '*Edge*' -or $browserPath -match '(?i)msedge') {
        return '--inprivate'
    }

    return '--incognito'
}

function Format-M365BrowserProcessArgumentList {
    [OutputType([string[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    return [string[]]@(
        foreach ($argument in $Arguments) {
            if ([string]::IsNullOrWhiteSpace($argument)) {
                continue
            }

            if ($argument -match '^(--[^=]+=)(.*)$') {
                $argumentPrefix = $Matches[1]
                $argumentValue = $Matches[2]

                if ($argumentValue -match '[\s"]') {
                    $escapedValue = $argumentValue.Replace('"', '\"')
                    $argumentPrefix + '"' + $escapedValue + '"'
                    continue
                }

                $argument
                continue
            }

            if ($argument -match '[\s"]') {
                $escapedArgument = $argument.Replace('"', '\"')
                '"' + $escapedArgument + '"'
                continue
            }

            $argument
        }
    )
}

function Get-M365BrowserLaunchArgumentList {
    [OutputType([string[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Browser,

        [Parameter(Mandatory)]
        [bool]$UsePrivateSession,

        [Parameter(Mandatory)]
        [int]$DebugPort,

        [Parameter(Mandatory)]
        [string]$ProfileDirectory,

        [Parameter(Mandatory)]
        [string]$StartUrl,

        [string]$UserAgent
    )

    $arguments = @(
        "--remote-debugging-port=$DebugPort",
        "--user-data-dir=$ProfileDirectory",
        "--profile-directory=$(Get-M365BrowserProfileDirectoryName)",
        '--new-window',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-default-apps'
    )

    # Investigate the brief post-auth Edge account picker flash later. The WebToBrowserSignIn disable-features experiment did not provide a reliable improvement, so it is not enabled by default.

    if ($UsePrivateSession) {
        $arguments = @((Get-M365BrowserPrivateModeArgument -Browser $Browser)) + $arguments
    }

    if ($UserAgent) {
        $arguments = @("--user-agent=$UserAgent") + $arguments
    }

    return [string[]]($arguments + @($StartUrl))
}

function Start-M365BrowserProcess {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that launches the browser process for authentication.')]
    [OutputType([System.Diagnostics.Process])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$BrowserPath,

        [Parameter(Mandatory)]
        [string[]]$ArgumentList,

        [switch]$SuppressBrowserOutput
    )

    $formattedArgumentList = Format-M365BrowserProcessArgumentList -Arguments $ArgumentList

    if ($SuppressBrowserOutput -and -not $IsWindows) {
        $redirectConfiguration = New-M365BrowserProcessRedirectConfiguration
        $process = Start-Process -FilePath $BrowserPath -ArgumentList $formattedArgumentList -PassThru -RedirectStandardOutput $redirectConfiguration.StandardOutputPath -RedirectStandardError $redirectConfiguration.StandardErrorPath
        $null = $process | Add-Member -NotePropertyName StandardOutputPath -NotePropertyValue $redirectConfiguration.StandardOutputPath -PassThru
        $null = $process | Add-Member -NotePropertyName StandardErrorPath -NotePropertyValue $redirectConfiguration.StandardErrorPath -PassThru
        return $process
    }

    return Start-Process -FilePath $BrowserPath -ArgumentList $formattedArgumentList -PassThru
}

function New-M365BrowserProcessRedirectConfiguration {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that allocates temporary redirect file paths for browser process output.')]
    [OutputType([pscustomobject])]
    [CmdletBinding()]
    param()

    $temporaryPath = [System.IO.Path]::GetTempPath()

    return [pscustomobject]@{
        StandardOutputPath = [System.IO.Path]::Combine($temporaryPath, ('m365-browser-stdout-' + [guid]::NewGuid().ToString('N') + '.log'))
        StandardErrorPath  = [System.IO.Path]::Combine($temporaryPath, ('m365-browser-stderr-' + [guid]::NewGuid().ToString('N') + '.log'))
    }
}

function Remove-M365BrowserProcessRedirectFiles {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that cleans up temporary redirect files created for browser process output.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Private helper operates on the redirect file set attached to a process object.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Process
    )

    $redirectPaths = @()

    if ($Process.PSObject.Properties['StandardOutputPath']) {
        $redirectPaths += [string]$Process.StandardOutputPath
    }

    if ($Process.PSObject.Properties['StandardErrorPath']) {
        $redirectPaths += [string]$Process.StandardErrorPath
    }

    foreach ($redirectPath in ($redirectPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)) {
        Remove-Item -LiteralPath $redirectPath -Force -ErrorAction SilentlyContinue
    }
}

function Wait-M365BrowserProcessExit {
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Process,

        [int]$TimeoutMilliseconds = 5000
    )

    if ($Process.PSObject.Methods.Name -contains 'WaitForExit') {
        return [bool]$Process.WaitForExit($TimeoutMilliseconds)
    }

    $deadline = (Get-Date).AddMilliseconds($TimeoutMilliseconds)
    do {
        Start-Sleep -Milliseconds 100

        if ($Process.PSObject.Methods.Name -contains 'Refresh') {
            $Process.Refresh()
        }

        if ($Process.HasExited) {
            return $true
        }
    } while ((Get-Date) -lt $deadline)

    return $false
}

function Stop-M365BrowserProcess {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that closes the dedicated browser process launched for authentication.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Process,

        [string]$BrowserWebSocketUrl,

        [int]$CloseTimeoutMilliseconds = 5000
    )

    if ($Process.PSObject.Methods.Name -contains 'Refresh') {
        $Process.Refresh()
    }

    if ($Process.HasExited) {
        return
    }

    if ($BrowserWebSocketUrl) {
        try {
            $null = Invoke-M365BrowserCdpCommand -WebSocketUrl $BrowserWebSocketUrl -Method 'Browser.close'
        }
        catch {
            Write-Verbose "Graceful browser shutdown failed: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if (Wait-M365BrowserProcessExit -Process $Process -TimeoutMilliseconds $CloseTimeoutMilliseconds) {
            return
        }
    }

    if ($Process.PSObject.Methods.Name -contains 'Refresh') {
        $Process.Refresh()
    }

    if ($Process.HasExited) {
        return
    }

    Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
    $null = Wait-M365BrowserProcessExit -Process $Process -TimeoutMilliseconds 1000
}

function Test-M365BrowserProcessOutputSuppression {
    [OutputType([bool])]
    [CmdletBinding()]
    param()

    return (-not $IsWindows) -and ($VerbosePreference -ne [System.Management.Automation.ActionPreference]::Continue)
}

function Get-M365BrowserSignInTimeoutError {
    [OutputType([System.Management.Automation.ErrorRecord])]
    [CmdletBinding()]
    param(
        [switch]$Sso,
        [switch]$Visible
    )

    $message = if ($Sso) {
        'SSO authentication did not complete before the timeout expired.'
    } else {
        'Browser sign-in timed out before authentication completed.'
    }
    if ($Sso -and -not $Visible) {
        $message += ' Retry with -Visible using the same profile and tenant.'
    } else {
        $message += ' Retry in the browser using the same profile and tenant.'
    }
    $message += ' Select the intended account and complete any MFA prompts.'
    return [System.Management.Automation.ErrorRecord]::new(
        [System.TimeoutException]::new($message),
        'M365PortalBrowserTimeout',
        [System.Management.Automation.ErrorCategory]::OperationTimeout,
        $null
    )
}

function Get-M365BrowserFreeTcpPort {
    [CmdletBinding()]
    param()

    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    } finally {
        $listener.Stop()
    }
}

function Get-M365BrowserCdpVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Port,

        [int]$TimeoutSeconds = 20,

        $Process
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $versionUri = "http://127.0.0.1:$Port/json/version"

    do {
        if ($Process) {
            $Process.Refresh()
            if ($Process.HasExited) {
                throw 'Browser sign-in launch failed: the browser exited before it became ready. Check the browser installation and retry.'
            }
        }

        try {
            return Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $versionUri -Method Get -ConnectionTimeoutSeconds 2 -OperationTimeoutSeconds 2 -ErrorAction Stop
        } catch {
            Start-Sleep -Milliseconds 500
        }
    } while ((Get-Date) -lt $deadline)

    throw 'Browser sign-in startup failed: the browser did not become ready. Check the browser profile and retry.'
}

function Get-M365BrowserTargetList {
    [OutputType([object[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Port
    )

    $targetUri = "http://127.0.0.1:$Port/json/list"
    $targets = Invoke-RestMethod -Debug:$false -Verbose:$false -Uri $targetUri -Method Get -ConnectionTimeoutSeconds 2 -OperationTimeoutSeconds 2 -ErrorAction Stop
    return @($targets | Where-Object { $_ })
}

function Get-M365BrowserPreferredWebSocketUrl {
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Port,

        [string]$FallbackWebSocketUrl
    )

    try {
        $targets = @(Get-M365BrowserTargetList -Port $Port)
    } catch {
        return $FallbackWebSocketUrl
    }

    $preferredTarget = @(
        $targets | Where-Object { $_.type -eq 'page' -and $_.url -like 'https://admin.cloud.microsoft/*' -and $_.webSocketDebuggerUrl }
        $targets | Where-Object { $_.type -eq 'page' -and $_.url -like 'https://login.microsoftonline.com/*' -and $_.webSocketDebuggerUrl }
        $targets | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl }
    ) | Where-Object { $_ } | Select-Object -First 1

    if ($preferredTarget) {
        return [string]$preferredTarget.webSocketDebuggerUrl
    }

    return $FallbackWebSocketUrl
}

function Get-M365BrowserPreferredTargetContext {
    [OutputType([pscustomobject])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Port,

        [string]$FallbackWebSocketUrl,

        [string]$TargetId,

        [string]$StartUrl,

        [switch]$RequireLaunchMatch
    )

    $context = [pscustomobject]@{
        Description        = $null
        Type               = $null
        WebSocketUrl       = $FallbackWebSocketUrl
        TargetId           = $null
        IsAdminApplication = $false
        RequireLaunchMatch = [bool]$RequireLaunchMatch
    }
    try {
        $pages = @(Get-M365BrowserTargetList -Port $Port | Where-Object { $_.type -eq 'page' })
    }
    catch {
        return $context
    }

    # A restored admin tab cannot stand in for the sign-in tab. Never switch
    # identities after a redirect, a missing target list, or a closed tab.
    $signInPages = @($pages | Where-Object {
        (Format-M365BrowserTargetDescription -Url $_.url) -in 'https://login.microsoftonline.com', 'https://login.microsoft.com'
    })
    if ($TargetId) {
        $matchesById = @($pages | Where-Object { $_.id -ceq $TargetId })
        if ($matchesById.Count -ne 1) { return $context }
        $page = $matchesById[0]
    }
    elseif ($pages.Count -eq 1 -and -not $RequireLaunchMatch) {
        $page = $pages[0]
    }
    else {
        # Once several pages have been observed, closing one cannot establish
        # which remaining page was launched for this connection.
        if ($pages.Count -gt 1) { $context.RequireLaunchMatch = $true }
        $launched = @($pages | Where-Object { $StartUrl -and $_.url -ceq $StartUrl })
        if ($launched.Count -eq 1) {
            $page = $launched[0]
        }
        elseif ($signInPages.Count -eq 1) {
            $page = $signInPages[0]
        }
        else {
            return $context
        }
    }

    $context.Description = Format-M365BrowserTargetDescription -Url $page.url
    $context.Type = 'page'
    if ($page.webSocketDebuggerUrl) {
        $context.WebSocketUrl = [string]$page.webSocketDebuggerUrl
    }
    if ([string]::IsNullOrWhiteSpace($page.id)) { return $context }
    $context.TargetId = [string]$page.id
    # Only the application page qualifies. The origin also hosts sign-in,
    # landing, error and API endpoints. Keep paths and queries out of diagnostics.
    $context.IsAdminApplication = $signInPages.Count -eq 0 -and
        -not [string]::IsNullOrWhiteSpace($page.webSocketDebuggerUrl) -and
        $context.Description -eq 'https://admin.cloud.microsoft' -and
        $page.url -match '\Ahttps://admin\.cloud\.microsoft(?::443)?/adminportal/?(?:[?#]|\z)'
    return $context
}

function Test-M365BrowserSignInCompletion {
    [OutputType([bool])]
    [CmdletBinding()]
    param(
        [int]$Port,
        [string]$TargetId,
        [datetime]$Deadline
    )

    if (-not $TargetId -or (Get-Date) -ge $Deadline) { return $false }
    $current = Get-M365BrowserPreferredTargetContext -Port $Port -TargetId $TargetId
    return $current.IsAdminApplication -and $current.TargetId -ceq $TargetId -and (Get-Date) -lt $Deadline
}

function Format-M365BrowserTargetDescription {
    [OutputType([string])]
    [CmdletBinding()]
    param([string]$Url)

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return $null
    }

    $approvedOrigins = @('admin.cloud.microsoft', 'admin.microsoft.com', 'm365.cloud.microsoft', 'login.microsoftonline.com', 'login.microsoft.com')
    $targetUri = $null
    if ([uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$targetUri) -and
        $targetUri.Scheme -eq 'https' -and $targetUri.IsDefaultPort -and -not $targetUri.UserInfo -and
        $targetUri.IdnHost -in $approvedOrigins) {
        return 'https://{0}' -f $targetUri.IdnHost
    }

    return 'unrecognized origin'
}

function Invoke-M365BrowserCdpCommand {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$WebSocketUrl,

        [Parameter(Mandatory)]
        [string]$Method,

        [hashtable]$Params
    )

    $webSocket = [System.Net.WebSockets.ClientWebSocket]::new()
    $cancellation = [System.Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(5))

    try {
        $webSocket.ConnectAsync($WebSocketUrl, $cancellation.Token).GetAwaiter().GetResult()

        $requestId = [System.Math]::Abs([guid]::NewGuid().GetHashCode())
        $payload = @{ id = $requestId; method = $Method }
        if ($Params) {
            $payload.params = $Params
        }

        $message = $payload | ConvertTo-Json -Compress -Depth 10
        $sendBuffer = [System.Text.Encoding]::UTF8.GetBytes($message)
        $webSocket.SendAsync(
            [System.ArraySegment[byte]]::new($sendBuffer),
            [System.Net.WebSockets.WebSocketMessageType]::Text,
            $true,
            $cancellation.Token
        ).GetAwaiter().GetResult()

        $receiveBuffer = [byte[]]::new(65536)

        while ($true) {
            $builder = [System.Text.StringBuilder]::new()
            do {
                $result = $webSocket.ReceiveAsync(
                    [System.ArraySegment[byte]]::new($receiveBuffer),
                    $cancellation.Token
                ).GetAwaiter().GetResult()

                if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                    throw 'The browser DevTools endpoint closed the WebSocket connection unexpectedly.'
                }

                $null = $builder.Append([System.Text.Encoding]::UTF8.GetString($receiveBuffer, 0, $result.Count))
            } while (-not $result.EndOfMessage)

            $response = $builder.ToString() | ConvertFrom-Json -Depth 20
            if ($response.id -ne $requestId) {
                continue
            }

            if ($null -ne $response.error) {
                throw "Browser DevTools command '$Method' failed. $(Get-M365SafeFailureDetail -ServiceCode $response.error.code)"
            }

            return $response.result
        }
    } finally {
        $webSocket.Dispose()
        $cancellation.Dispose()
    }
}

function Get-M365BrowserCookieJar {
    [OutputType([object[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$WebSocketUrl
    )

    $cookieResult = $null
    $commandSucceeded = $false

    foreach ($method in @('Network.getAllCookies', 'Network.getCookies', 'Storage.getCookies')) {
        try {
            $result = Invoke-M365BrowserCdpCommand -WebSocketUrl $WebSocketUrl -Method $method
            $commandSucceeded = $true
        } catch {
            continue
        }

        $cookieResult = @(
            @($result) | Where-Object {
                $_ -and $_.PSObject.Properties['cookies']
            }
        ) | Select-Object -Last 1

        if ($cookieResult) {
            break
        }
    }

    if (-not $commandSucceeded) {
        throw 'The browser DevTools endpoint did not respond to cookie polling.'
    }

    if ($null -eq $cookieResult -or $null -eq $cookieResult.cookies) {
        return @()
    }

    return @($cookieResult.cookies)
}

function Get-M365BrowserCookieValue {
    [CmdletBinding()]
    param(
        [object[]]$Cookies,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$DomainLike
    )

    if ($null -eq $Cookies -or $Cookies.Count -eq 0) {
        return $null
    }

    $cookieMatches = @(
        $Cookies | Where-Object {
            $_.name -eq $Name -and
            $_.value -and
            (-not $DomainLike -or [string]$_.domain -like $DomainLike)
        }
    )

    if (-not $cookieMatches) {
        return $null
    }

    return ($cookieMatches | Select-Object -First 1).value
}

function New-M365BrowserPortalWebSession {
    [OutputType([Microsoft.PowerShell.Commands.WebRequestSession])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that creates an in-memory WebRequestSession only.')]
    [CmdletBinding()]
    param(
        [object[]]$Cookies,

        [string]$UserAgent
    )

    $requiredCookieNames = 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie', 's.AjaxSessionKey'
    $requiredCookieValues = @{}
    foreach ($cookieName in $requiredCookieNames) {
        $requiredCookieValues[$cookieName] = Get-M365BrowserCookieValue -Cookies $Cookies -Name $cookieName -DomainLike 'admin.cloud.microsoft'
    }

    $missingCookies = @($requiredCookieNames | Where-Object { [string]::IsNullOrWhiteSpace($requiredCookieValues[$_]) })
    if ($missingCookies.Count -gt 0) {
        return $null
    }

    $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
    if ($UserAgent) {
        $session.UserAgent = $UserAgent
    }

    foreach ($cookieName in @('RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie', 's.AjaxSessionKey', 's.SessID', 's.UserTenantId', 's.userid', 'x-portal-routekey', 'UserLoginRef')) {
        $cookieValue = Get-M365BrowserCookieValue -Cookies $Cookies -Name $cookieName -DomainLike 'admin.cloud.microsoft'
        if ([string]::IsNullOrWhiteSpace($cookieValue)) {
            continue
        }

        $session.Cookies.Add([System.Net.Cookie]::new($cookieName, $cookieValue, '/', 'admin.cloud.microsoft'))
    }

    return $session
}

function Invoke-M365BrowserAuthentication {
    <#
    .SYNOPSIS
        Waits for the browser to complete admin portal sign-in.

    .DESCRIPTION
        This helper launches a dedicated Chromium-based browser profile, waits for the user to
        complete the sign-in, and reads the resulting cookies through the local DevTools protocol.

        When the Microsoft 365 admin portal session cookies are already present, those are
        returned so the caller can connect directly through the normal portal bootstrap path.
        Account selection and MFA remain in the browser until sign-in completes or times out.

        This is an internal function used by Connect-M365Portal -Browser.

    .PARAMETER Username
        Optional username to display to the user while they complete the sign-in.

    .PARAMETER TenantId
        Optional tenant identifier to scope the Entra authorize prompt.

    .PARAMETER TimeoutSeconds
        Maximum time to wait for the browser sign-in to complete.

    .PARAMETER BrowserPath
        Optional browser executable path or command name.

    .PARAMETER ProfilePath
        Optional dedicated browser profile path.

    .PARAMETER ResetProfile
        Clears the dedicated browser profile before launching the sign-in flow.

    .PARAMETER PrivateSession
        Uses a temporary private/incognito browser session instead of the default dedicated profile.

    .PARAMETER UserAgent
        Optional User-Agent override for the launched browser.

    .OUTPUTS
        PSCustomObject containing browser authentication artifacts.

    .EXAMPLE
        $cookie = Invoke-M365BrowserAuthentication -Username 'admin@contoso.com'

        Launches a supported browser, waits for sign-in to complete, and returns the captured browser authentication artifacts.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    param(
        [string]$Username,

        [string]$TenantId,

        [ValidateRange(30, 1800)]
        [int]$TimeoutSeconds = 300,

        [string]$BrowserPath,

        [string]$ProfilePath,

        [switch]$ResetProfile,

        [switch]$PrivateSession,

        [string]$UserAgent
    )

    $browser = Resolve-M365BrowserPath -BrowserPath $BrowserPath
    $debugPort = Get-M365BrowserFreeTcpPort
    $profileConfiguration = Resolve-M365BrowserProfileConfiguration -ProfilePath $ProfilePath -ResetProfile:$ResetProfile -PrivateSession:$PrivateSession
    $profileDirectory = $profileConfiguration.ProfilePath

    $browserProcess = $null
    $browserWebSocketUrl = $null

    try {
        $startUrl = Get-M365BrowserInteractiveStartUrl -Username $Username -TenantId $TenantId -UserAgent $UserAgent
        $arguments = Get-M365BrowserLaunchArgumentList -Browser $browser -UsePrivateSession:$profileConfiguration.UsePrivateSession -DebugPort $debugPort -ProfileDirectory $profileDirectory -StartUrl $startUrl -UserAgent $UserAgent

        Write-Host "Launching $($browser.Name) for browser sign-in..."
        if ($profileConfiguration.UsePrivateSession) {
            Write-Host 'Using a temporary private browser session.'
        } else {
            Write-Host "Using dedicated browser profile: $profileDirectory"
        }
        if ($Username) {
            Write-Host "Complete the sign-in in the browser with account: $Username"
        } else {
            Write-Host 'Complete the sign-in in the browser with the target account.'
        }

        try {
            $browserProcess = Start-M365BrowserProcess -BrowserPath $browser.Path -ArgumentList $arguments -SuppressBrowserOutput:(Test-M365BrowserProcessOutputSuppression)
        }
        catch {
            throw 'Browser sign-in launch failed: the browser could not be started. Check the browser installation and retry.'
        }
        $versionInfo = Get-M365BrowserCdpVersion -Port $debugPort -TimeoutSeconds 20 -Process $browserProcess
        $browserWebSocketUrl = $versionInfo.webSocketDebuggerUrl
        if ([string]::IsNullOrWhiteSpace($browserWebSocketUrl)) {
            throw 'Browser sign-in startup failed: the browser did not become ready. Check the browser profile and retry.'
        }

        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $selectedPortalWebSession = $null
        $lastObservedTargetDescription = $null
        $signInTargetId = $null
        $requireLaunchMatch = $false
        $lastPollFailed = $false

        do {
            Start-Sleep -Seconds 2
            if ((Get-Date) -ge $deadline) { break }

            if ($browserProcess) {
                $browserProcess.Refresh()
                if ($browserProcess.HasExited) {
                    throw 'Browser sign-in stopped because the browser closed before authentication completed. Retry sign-in.'
                }
            }

            try {
                $targetContext = Get-M365BrowserPreferredTargetContext -Port $debugPort -TargetId $signInTargetId -StartUrl $startUrl -RequireLaunchMatch:$requireLaunchMatch
                if (-not $signInTargetId) {
                    $signInTargetId = $targetContext.TargetId
                    $requireLaunchMatch = $targetContext.RequireLaunchMatch
                }
                $lastPollFailed = $false
                $currentTargetDescription = $targetContext.Description
                if ($currentTargetDescription -and $currentTargetDescription -ne $lastObservedTargetDescription) {
                    $lastObservedTargetDescription = $currentTargetDescription
                    Write-Verbose "Observed browser page: $currentTargetDescription"
                }

                if (-not $signInTargetId -or -not $targetContext.IsAdminApplication) { continue }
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
                $selectedPortalWebSession = $candidate
                break
            }
        } while ((Get-Date) -lt $deadline)

        if (-not $selectedPortalWebSession) {
            if ($lastPollFailed) {
                throw 'Browser sign-in lost its browser connection before completion. Check that the browser is running and retry.'
            }
            throw (Get-M365BrowserSignInTimeoutError)
        }

        return [pscustomobject]@{
            PortalWebSession    = $selectedPortalWebSession
            RetainedProfilePath = if (-not $profileConfiguration.CleanupProfileOnExit) { $profileDirectory }
        }
    } finally {
        if ($browserProcess) {
            Stop-M365BrowserProcess -Process $browserProcess -BrowserWebSocketUrl $browserWebSocketUrl
            Remove-M365BrowserProcessRedirectFiles -Process $browserProcess
        }

        if ($profileConfiguration.CleanupProfileOnExit) {
            Start-Sleep -Milliseconds 500
            Remove-Item -LiteralPath $profileDirectory -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
