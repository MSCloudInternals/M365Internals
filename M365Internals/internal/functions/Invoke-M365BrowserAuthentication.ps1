function Resolve-M365BrowserPathFromCandidateSet {
    <#
    .SYNOPSIS
        Finds the first available browser in an ordered list.

    .DESCRIPTION
        Checks each candidate's application command before its literal file path. List order
        determines precedence.

    .PARAMETER Candidates
        Object array of records with Name and a CommandName or FilePath.

    .OUTPUTS
        PSCustomObject with Path and Name, or null if no candidate matches.

    .EXAMPLE
        Get-Command -Name Resolve-M365BrowserPathFromCandidateSet -Syntax
    #>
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
    <#
    .SYNOPSIS
        Locates a supported browser on Windows.

    .DESCRIPTION
        Checks application commands before standard installation paths and throws if none match.

    .OUTPUTS
        PSCustomObject with Path and Name.

    .EXAMPLE
        Get-Command -Name Resolve-M365WindowsBrowserPath -Syntax
    #>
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
    <#
    .SYNOPSIS
        Lists the browser candidates for macOS.

    .DESCRIPTION
        Orders command names before system and user application paths. Discovery checks availability
        separately.

    .OUTPUTS
        PSCustomObject records with Name and either CommandName or FilePath.

    .EXAMPLE
        Get-Command -Name Get-M365MacOSBrowserCandidateSet -Syntax
    #>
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

function Resolve-M365MacOSAppBundleExecutablePath {
    <#
    .SYNOPSIS
        Selects an executable file from a macOS application bundle.

    .DESCRIPTION
        Prefers a file named after the bundle, then the first available file. A missing or empty
        executable directory raises an error.

    .PARAMETER BundlePath
        String identifying the application bundle directory.

    .OUTPUTS
        PSCustomObject with the selected file's full Path and Name.

    .EXAMPLE
        Get-Command -Name Resolve-M365MacOSAppBundleExecutablePath -Syntax
    #>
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
    <#
    .SYNOPSIS
        Locates a supported browser on Linux.

    .DESCRIPTION
        Checks application commands before fixed executable paths and throws if none match.

    .OUTPUTS
        PSCustomObject with Path and Name.

    .EXAMPLE
        Get-Command -Name Resolve-M365LinuxBrowserPath -Syntax
    #>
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
    <#
    .SYNOPSIS
        Resolves a browser selection for the current platform.

    .DESCRIPTION
        An explicit selection takes precedence and fails if unresolved. An omitted selection uses
        platform discovery.

    .PARAMETER BrowserPath
        Optional string naming an executable file, application command or macOS bundle.

    .OUTPUTS
        PSCustomObject with Path and Name.

    .EXAMPLE
        Get-Command -Name Resolve-M365BrowserPath -Syntax
    #>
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
        $match = Resolve-M365BrowserPathFromCandidateSet -Candidates (Get-M365MacOSBrowserCandidateSet)

        if ($match) {
            return $match
        }

        throw 'No supported Chromium-based browser was found on macOS. Install Microsoft Edge, Google Chrome, Brave, Chromium, or specify -BrowserPath.'
    }

    if ($IsLinux) {
        return Resolve-M365LinuxBrowserPath
    }

    throw 'Connect-M365Portal -Browser is not supported on this operating system.'
}

function Get-M365BrowserDefaultProfilePath {
    <#
    .SYNOPSIS
        Determines the default browser data directory for the current user.

    .DESCRIPTION
        Builds a platform-specific path without creating the directory. Unsupported platforms raise an
        error.

    .PARAMETER Sso
        Selects the separate SSO user data directory.

    .OUTPUTS
        String containing the default user data path.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserDefaultProfilePath -Syntax
    #>
    [CmdletBinding()]
    param([switch]$Sso)

    if ($IsWindows) {
        $name = if ($Sso) { 'SsoEdgeProfile' } else { 'BrowserProfile' }
        return Join-Path $env:LOCALAPPDATA "M365Internals\$name"
    }

    if ($IsMacOS) {
        $name = if ($Sso) { 'SsoBrowserProfile' } else { 'BrowserProfile' }
        return Join-Path $HOME "Library/Application Support/M365Internals/$name"
    }

    if ($IsLinux) {
        $name = if ($Sso) { 'sso-browser-profile' } else { 'browser-profile' }
        return Join-Path $HOME ".config/M365Internals/$name"
    }

    if ($Sso) {
        throw 'Connect-M365PortalBySSO is not supported on this operating system.'
    }
    throw 'Connect-M365Portal -Browser is not supported on this operating system.'
}

function Get-M365BrowserProfileDirectoryName {
    <#
    .SYNOPSIS
        Supplies the shared name of the dedicated browser profile.

    .DESCRIPTION
        Keeps profile initialization, directory lookup and browser arguments consistent.

    .OUTPUTS
        String containing the profile directory name.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserProfileDirectoryName -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param()

    return 'M365Internals'
}

function ConvertTo-M365BrowserJsonConfigurationObject {
    <#
    .SYNOPSIS
        Converts parsed browser settings into editable values.

    .DESCRIPTION
        Recursively maps dictionaries and property records to hashtables. Enumerates collections while
        treating strings as scalar values.

    .PARAMETER InputObject
        Object representing a parsed setting or subtree. May be null.

    .OUTPUTS
        Hashtable, converted collection items, scalar value or null.

    .EXAMPLE
        Get-Command -Name ConvertTo-M365BrowserJsonConfigurationObject -Syntax
    #>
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
    <#
    .SYNOPSIS
        Reads a browser configuration file into a mutable dictionary.

    .DESCRIPTION
        Missing or blank files yield an empty hashtable. Existing content must represent a JSON
        object.

    .PARAMETER Path
        String containing the literal configuration file path.

    .OUTPUTS
        Hashtable of settings.

    .EXAMPLE
        Get-Command -Name Read-M365BrowserJsonConfigurationFile -Syntax
    #>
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
    <#
    .SYNOPSIS
        Updates a nested browser setting in memory.

    .DESCRIPTION
        Mutates the supplied dictionary in place. Missing or non-dictionary intermediate entries
        become hashtables.

    .PARAMETER Configuration
        Mutable IDictionary containing the root settings.

    .PARAMETER Path
        String array of keys in order from the root to the final setting.

    .PARAMETER Value
        Object to assign to the final key. May be null.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Set-M365BrowserJsonConfigurationValue -Syntax
    #>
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
    <#
    .SYNOPSIS
        Writes browser settings as UTF-8 JSON.

    .DESCRIPTION
        Creates the parent directory if needed and replaces the file contents. Serialization uses a
        depth limit of 100.

    .PARAMETER Path
        String containing the destination file path.

    .PARAMETER Configuration
        IDictionary representing the complete settings object.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Write-M365BrowserJsonConfigurationFile -Syntax
    #>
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
    <#
    .SYNOPSIS
        Prepares the dedicated profile and its settings.

    .DESCRIPTION
        When the named profile is absent, migrates the legacy default directory or creates a new
        profile. SSO additionally prepares Default on Windows and reuses the
        existing Chromium directory without changing preferences on Unix.

    .PARAMETER ProfilePath
        String path to the dedicated user data root.

    .PARAMETER Sso
        Prepares the SSO profile instead of migrating the named browser profile.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Initialize-M365BrowserProfile -Syntax
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that prepares the dedicated browser profile.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ProfilePath,

        [switch]$Sso
    )

    if ($Sso -and -not $IsWindows) {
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
    if ($Sso) {
        $profileDirectory = $defaultProfilePath
        if (-not (Test-Path -LiteralPath $profileDirectory)) {
            $null = New-Item -ItemType Directory -Path $profileDirectory -Force
        }
    }
    else {
        $profileDirectoryName = Get-M365BrowserProfileDirectoryName
        $profileDirectory = Join-Path $ProfilePath $profileDirectoryName
        if (-not (Test-Path -LiteralPath $profileDirectory -PathType Container)) {
            if (Test-Path -LiteralPath $defaultProfilePath -PathType Container) {
                Move-Item -LiteralPath $defaultProfilePath -Destination $profileDirectory -Force
            }
            else {
                $null = New-Item -ItemType Directory -Path $profileDirectory -Force
            }
        }

        $localStatePath = Join-Path $ProfilePath 'Local State'
        $localState = Read-M365BrowserJsonConfigurationFile -Path $localStatePath
        Set-M365BrowserJsonConfigurationValue -Configuration $localState -Path @('profile', 'last_used') -Value $profileDirectoryName
        Write-M365BrowserJsonConfigurationFile -Path $localStatePath -Configuration $localState
    }

    $preferencesPath = Join-Path $profileDirectory 'Preferences'
    $preferences = Read-M365BrowserJsonConfigurationFile -Path $preferencesPath
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('sync', 'requested') -Value $false
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('signin', 'allowed') -Value $true
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('browser', 'has_seen_welcome_page') -Value $true
    if (-not $Sso) {
        Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('profile', 'name') -Value $profileDirectoryName
    }
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('profile', 'exit_type') -Value 'Normal'
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'restore_on_startup') -Value 5
    Set-M365BrowserJsonConfigurationValue -Configuration $preferences -Path @('session', 'startup_urls') -Value @()
    Write-M365BrowserJsonConfigurationFile -Path $preferencesPath -Configuration $preferences
}

function Reset-M365BrowserProfileDirectory {
    <#
    .SYNOPSIS
        Removes a verified browser data directory during an explicit reset.

    .DESCRIPTION
        Leaves missing or empty directories alone. Rejects linked paths and checks layout metadata
        before recursive removal. Failure messages omit the path.

    .PARAMETER ProfilePath
        String containing the absolute user data path validated by the caller.

    .PARAMETER Sso
        Switch selecting the SSO-specific error identifier.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Reset-M365BrowserProfileDirectory -Syntax
    #>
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
    <#
    .SYNOPSIS
        Determines the browser profile path and cleanup policy.

    .DESCRIPTION
        Validates persistent paths before reset or initialization. A temporary profile requires caller
        cleanup and excludes an explicit profile path.

    .PARAMETER ProfilePath
        Optional string overriding the default user data directory.

    .PARAMETER ResetProfile
        Switch requesting a reset of the persistent directory.

    .PARAMETER PrivateSession
        Switch selecting a temporary user data directory.

    .PARAMETER Sso
        Switch selecting platform-specific SSO profile handling.

    .OUTPUTS
        PSCustomObject with ProfilePath, UsePrivateSession and CleanupProfileOnExit.

    .EXAMPLE
        Get-Command -Name Resolve-M365BrowserProfileConfiguration -Syntax
    #>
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
        $ProfilePath = Get-M365BrowserDefaultProfilePath -Sso:$Sso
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

    # Persistent Windows SSO migrates the named profile here before preparing
    # Default inside the SSO cleanup boundary. Unix SSO skips migration.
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
    <#
    .SYNOPSIS
        Determines the initial address for an interactive browser window.

    .DESCRIPTION
        Preserves an existing prompt choice and supplies a default only when absent. The returned
        address is private.

    .PARAMETER Username
        Optional string identifying the intended user.

    .PARAMETER TenantId
        Optional string identifying the tenant context.

    .PARAMETER UserAgent
        Optional string overriding the client identification.

    .OUTPUTS
        String containing the initial URL.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserInteractiveStartUrl -Syntax
    #>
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
    <#
    .SYNOPSIS
        Selects the private browsing option for a browser.

    .DESCRIPTION
        Uses the browser name or executable path to distinguish Edge from other supported browsers.

    .PARAMETER Browser
        Resolved browser object with Name and Path properties.

    .OUTPUTS
        String containing the browser-specific option.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserPrivateModeArgument -Syntax
    #>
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
    <#
    .SYNOPSIS
        Formats individual browser arguments for process creation.

    .DESCRIPTION
        Skips blank entries and quotes arguments as needed. For options with an assigned value,
        quoting applies only to the value.

    .PARAMETER Arguments
        String array of unformatted process arguments.

    .OUTPUTS
        Strings in the original argument order.

    .EXAMPLE
        Get-Command -Name Format-M365BrowserProcessArgumentList -Syntax
    #>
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
    <#
    .SYNOPSIS
        Builds the ordered arguments for the dedicated browser.

    .DESCRIPTION
        Keeps optional overrides ahead of the standard arguments and the initial address last. Process
        argument quoting is handled separately.

    .PARAMETER Browser
        Resolved browser object with Name and Path properties.

    .PARAMETER UsePrivateSession
        Boolean indicating whether private browsing is requested.

    .PARAMETER DebugPort
        Integer port assigned to the browser interface.

    .PARAMETER ProfileDirectory
        String path to the user data root.

    .PARAMETER StartUrl
        String containing the initial address.

    .PARAMETER UserAgent
        Optional string overriding the client identification.

    .PARAMETER Sso
        Use SSO launch flags and let Chromium select the profile within the data directory.

    .PARAMETER Visible
        Omit headless arguments for SSO.

    .OUTPUTS
        Strings representing individual launch arguments.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserLaunchArgumentList -Syntax
    #>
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

        [string]$UserAgent,

        [switch]$Sso,

        [switch]$Visible
    )

    $arguments = @(
        if ($UserAgent) {
            "--user-agent=$UserAgent"
        }
        if ($UsePrivateSession) {
            Get-M365BrowserPrivateModeArgument -Browser $Browser
        }
        if ($Sso -and -not $Visible) {
            '--headless=new'
            '--log-level=3'
            '--disable-gpu'
            '--disable-extensions'
            '--disable-sync'
            '--disable-background-networking'
            '--disable-component-update'
        }
        "--remote-debugging-port=$DebugPort"
        "--user-data-dir=$ProfileDirectory"
        if (-not $Sso) {
            "--profile-directory=$(Get-M365BrowserProfileDirectoryName)"
            '--new-window'
        }
        '--no-first-run'
        '--no-default-browser-check'
        '--disable-default-apps'
        # Disabling WebToBrowserSignIn did not reliably prevent the interactive Edge account picker.
        if ($Sso -and $IsWindows) {
            '--remote-allow-origins=*'
            '--disable-features=msEdgeSyncConsent,EdgeSync,msEdgeWelcomePage,msEdgeSidebarV2'
        }
        $StartUrl
    )

    return [string[]]$arguments
}

function Start-M365BrowserProcess {
    <#
    .SYNOPSIS
        Starts the dedicated browser process.

    .DESCRIPTION
        Formats arguments before launch. Interactive output files are tracked for cleanup.
        SSO discards debugging output and reports launch failures without arguments.

    .PARAMETER BrowserPath
        String path to the resolved executable.

    .PARAMETER ArgumentList
        String array of unformatted launch arguments.

    .PARAMETER SuppressBrowserOutput
        Switch requesting output redirection on non-Windows platforms.

    .PARAMETER Sso
        Selects SSO window, redirection and error handling.

    .PARAMETER Visible
        Keeps the SSO browser window visible on Windows.

    .OUTPUTS
        System.Diagnostics.Process for the launched application.

    .EXAMPLE
        Get-Command -Name Start-M365BrowserProcess -Syntax
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that launches the browser process for authentication.')]
    [OutputType([System.Diagnostics.Process])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$BrowserPath,

        [Parameter(Mandatory)]
        [string[]]$ArgumentList,

        [switch]$SuppressBrowserOutput,

        [switch]$Sso,

        [switch]$Visible
    )

    $formattedArgumentList = Format-M365BrowserProcessArgumentList -Arguments $ArgumentList

    $options = @{}
    if ($Sso) {
        $options.ErrorAction = 'Stop'
        # Chromium prints its debugging endpoint to stderr even on successful startup.
        if (-not $IsWindows) {
            $options.RedirectStandardError = '/dev/null'
        }
        elseif (-not $Visible) {
            $options.WindowStyle = 'Hidden'
            $options.RedirectStandardError = 'NUL'
        }
    }
    elseif ($SuppressBrowserOutput -and -not $IsWindows) {
        $temporaryPath = [System.IO.Path]::GetTempPath()
        $options.RedirectStandardOutput = [System.IO.Path]::Combine($temporaryPath, ('m365-browser-stdout-' + [guid]::NewGuid().ToString('N') + '.log'))
        $options.RedirectStandardError = [System.IO.Path]::Combine($temporaryPath, ('m365-browser-stderr-' + [guid]::NewGuid().ToString('N') + '.log'))
    }

    try {
        $process = Start-Process -FilePath $BrowserPath -ArgumentList $formattedArgumentList -PassThru @options
    }
    catch {
        if ($Sso) {
            throw 'SSO browser launch failed. Check the browser installation and retry.'
        }
        throw
    }

    if ($options.ContainsKey('RedirectStandardOutput')) {
        $process | Add-Member -NotePropertyName StandardOutputPath -NotePropertyValue $options.RedirectStandardOutput
        $process | Add-Member -NotePropertyName StandardErrorPath -NotePropertyValue $options.RedirectStandardError
    }
    return $process
}

function Remove-M365BrowserProcessRedirectFiles {
    <#
    .SYNOPSIS
        Cleans up temporary browser output files.

    .DESCRIPTION
        Attempts removal once per distinct nonblank path attached to the process. Missing properties
        and files are tolerated.

    .PARAMETER Process
        Process object with optional StandardOutputPath and StandardErrorPath properties.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Remove-M365BrowserProcessRedirectFiles -Syntax
    #>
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
    <#
    .SYNOPSIS
        Waits for the browser process to exit.

    .DESCRIPTION
        Uses WaitForExit when available. Otherwise polls HasExited and refreshes process state when
        supported.

    .PARAMETER Process
        Object exposing WaitForExit or HasExited.

    .PARAMETER TimeoutMilliseconds
        Integer wait interval in milliseconds, defaulting to 5000.

    .OUTPUTS
        Boolean indicating whether exit was observed.

    .EXAMPLE
        Get-Command -Name Wait-M365BrowserProcessExit -Syntax
    #>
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
    <#
    .SYNOPSIS
        Closes the dedicated browser process.

    .DESCRIPTION
        Skips an exited process. When graceful shutdown is available, allows time for exit before
        attempting forced termination.

    .PARAMETER Process
        Process object exposing Id and HasExited.

    .PARAMETER BrowserWebSocketUrl
        Optional string identifying the browser connection for graceful shutdown.

    .PARAMETER CloseTimeoutMilliseconds
        Integer graceful shutdown wait in milliseconds, defaulting to 5000.

    .OUTPUTS
        None.

    .EXAMPLE
        Get-Command -Name Stop-M365BrowserProcess -Syntax
    #>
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
    <#
    .SYNOPSIS
        Determines whether browser output should be redirected.

    .DESCRIPTION
        Reads the platform and verbose preference. Windows and a verbose preference of Continue both
        disable suppression.

    .OUTPUTS
        Boolean indicating whether to suppress process output.

    .EXAMPLE
        Get-Command -Name Test-M365BrowserProcessOutputSuppression -Syntax
    #>
    [OutputType([bool])]
    [CmdletBinding()]
    param()

    return (-not $IsWindows) -and ($VerbosePreference -ne [System.Management.Automation.ActionPreference]::Continue)
}

function Get-M365BrowserSignInTimeoutError {
    <#
    .SYNOPSIS
        Builds the browser timeout error record.

    .DESCRIPTION
        Varies the message by mode and visibility while retaining a common error identifier and
        category. The caller decides when to throw.

    .PARAMETER Sso
        Switch selecting the SSO message.

    .PARAMETER Visible
        Switch indicating that the browser window was visible.

    .OUTPUTS
        System.Management.Automation.ErrorRecord containing a TimeoutException.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserSignInTimeoutError -Syntax
    #>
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
    <#
    .SYNOPSIS
        Identifies an available loopback TCP port.

    .DESCRIPTION
        Releases the temporary listener before returning, so the port remains unreserved.

    .OUTPUTS
        Int32 containing the assigned port number.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserFreeTcpPort -Syntax
    #>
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
    <#
    .SYNOPSIS
        Waits for browser version metadata to become available.

    .DESCRIPTION
        Retries transient failures until the deadline. An observed process exit or expired retry
        window raises an error.

    .PARAMETER Port
        Integer port for the local browser interface.

    .PARAMETER TimeoutSeconds
        Integer retry window in seconds, defaulting to 20.

    .PARAMETER Process
        Optional process object exposing Refresh and HasExited.

    .OUTPUTS
        Object containing browser and protocol version metadata.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserCdpVersion -Syntax
    #>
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
    <#
    .SYNOPSIS
        Lists the browser's current targets.

    .DESCRIPTION
        Filters empty entries from the response and leaves target selection to the caller.

    .PARAMETER Port
        Integer port for the local browser interface.

    .OUTPUTS
        Zero or more target objects.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserTargetList -Syntax
    #>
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

function Get-M365BrowserDebuggerUrl {
    <#
    .SYNOPSIS
        Validates a browser connection address.

    .DESCRIPTION
        Requires a browser-level loopback address matching the expected port. Rejected addresses raise
        a generic error.

    .PARAMETER Port
        Integer port expected by the caller.

    .PARAMETER WebSocketUrl
        String containing the candidate browser WebSocket address.

    .OUTPUTS
        String containing the original validated address.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserDebuggerUrl -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [int]$Port,
        [string]$WebSocketUrl
    )

    $endpoint = $null
    if (-not [uri]::TryCreate($WebSocketUrl, [UriKind]::Absolute, [ref]$endpoint) -or
        $endpoint.Scheme -ne 'ws' -or $endpoint.UserInfo -or $endpoint.Port -ne $Port -or
        $endpoint.IdnHost -notin '127.0.0.1', 'localhost', '::1' -or
        $endpoint.AbsolutePath -notlike '/devtools/browser/*') {
        throw 'Browser sign-in startup failed: the browser did not become ready. Check the browser profile and retry.'
    }

    return $WebSocketUrl
}

function Open-M365BrowserSignInTab {
    <#
    .SYNOPSIS
        Creates a dedicated browser tab and identifies it for the caller.

    .DESCRIPTION
        Rejects unrecognized origins and treats a missing or blank tab identifier as a failure.

    .PARAMETER BrowserWebSocketUrl
        String identifying the browser connection.

    .PARAMETER StartUrl
        String containing the proposed initial address.

    .OUTPUTS
        String containing the new target identifier.

    .EXAMPLE
        Get-Command -Name Open-M365BrowserSignInTab -Syntax
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param(
        [string]$BrowserWebSocketUrl,
        [string]$StartUrl
    )

    if ((Format-M365BrowserTargetDescription -Url $StartUrl) -notin
        'https://admin.cloud.microsoft', 'https://login.microsoftonline.com', 'https://login.microsoft.com') {
        throw 'Cannot open the sign-in tab because the sign-in address was not recognized.'
    }

    try {
        $result = Invoke-M365BrowserCdpCommand -WebSocketUrl $BrowserWebSocketUrl -Method 'Target.createTarget' -Params @{ url = $StartUrl }
    }
    catch {
        throw 'The browser could not open the sign-in tab. Close the dedicated browser and retry.'
    }

    if ($result.targetId -isnot [string] -or [string]::IsNullOrWhiteSpace($result.targetId)) {
        throw 'The browser did not identify the new sign-in tab. Close the dedicated browser and retry.'
    }
    return $result.targetId
}

function Get-M365BrowserPreferredTargetContext {
    <#
    .SYNOPSIS
        Describes the page associated with a specific browser target.

    .DESCRIPTION
        Requires one exact, case-sensitive page match. Lookup failures and ambiguous results yield an
        empty context without substituting another tab.

    .PARAMETER Port
        Integer port for the local browser interface.

    .PARAMETER TargetId
        String identifying the expected page.

    .OUTPUTS
        PSCustomObject with target metadata and an IsAdminApplication flag.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserPreferredTargetContext -Syntax
    #>
    [OutputType([pscustomobject])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Port,

        [Parameter(Mandatory)]
        [string]$TargetId
    )

    $context = [pscustomobject]@{
        Description        = $null
        Type               = $null
        WebSocketUrl       = $null
        TargetId           = $null
        IsAdminApplication = $false
    }
    # A missing or closed sign-in tab can never be replaced by a restored tab.
    try {
        $pages = @(Get-M365BrowserTargetList -Port $Port | Where-Object {
            $_.type -eq 'page' -and $_.id -is [string] -and $_.id -ceq $TargetId
        })
    }
    catch {
        return $context
    }

    if ($pages.Count -ne 1) { return $context }
    $page = $pages[0]
    $context.Description = Format-M365BrowserTargetDescription -Url $page.url
    $context.Type = 'page'
    if ($page.webSocketDebuggerUrl) {
        $context.WebSocketUrl = [string]$page.webSocketDebuggerUrl
    }
    $context.TargetId = $TargetId
    # Only the application page qualifies. The origin also hosts sign-in,
    # landing, error and API endpoints. Keep paths and queries out of diagnostics.
    $context.IsAdminApplication = -not [string]::IsNullOrWhiteSpace($page.webSocketDebuggerUrl) -and
        $context.Description -eq 'https://admin.cloud.microsoft' -and
        $page.url -match '\Ahttps://admin\.cloud\.microsoft(?::443)?/(?:adminportal/?(?:[?#]|\z)|(?:\?)?\#/homepage\z)'
    return $context
}

function Test-M365BrowserSignInCompletion {
    <#
    .SYNOPSIS
        Checks whether the designated page meets the completion criteria in time.

    .DESCRIPTION
        Checks the deadline before and after lookup. A missing or mismatched target cannot qualify.

    .PARAMETER Port
        Integer port for the local browser interface.

    .PARAMETER TargetId
        String identifying the expected page.

    .PARAMETER Deadline
        DateTime marking the exclusive cutoff for completion.

    .OUTPUTS
        Boolean indicating timely completion for the expected target.

    .EXAMPLE
        Get-Command -Name Test-M365BrowserSignInCompletion -Syntax
    #>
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
    <#
    .SYNOPSIS
        Reduces a browser address to a diagnostic label.

    .DESCRIPTION
        Retains only an approved origin and omits all path and query data. Other nonblank addresses
        share a generic label.

    .PARAMETER Url
        String containing the page address to classify.

    .OUTPUTS
        String containing the origin or fallback label, or null for blank input.

    .EXAMPLE
        Get-Command -Name Format-M365BrowserTargetDescription -Syntax
    #>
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
    <#
    .SYNOPSIS
        Handles one Chrome DevTools Protocol request.

    .DESCRIPTION
        Matches responses by request identifier and reports protocol errors. Disposes connection and
        cancellation resources even on failure.

    .PARAMETER WebSocketUrl
        String identifying the browser or page connection.

    .PARAMETER Method
        String naming the protocol operation.

    .PARAMETER Params
        Optional hashtable of operation parameters.

    .OUTPUTS
        Result object from the matching response.

    .EXAMPLE
        Get-Command -Name Invoke-M365BrowserCdpCommand -Syntax
    #>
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
    <#
    .SYNOPSIS
        Returns browser cookie records for internal use.

    .DESCRIPTION
        Distinguishes a successful empty result from complete request failure, which raises an error.
        Records must stay out of diagnostics.

    .PARAMETER WebSocketUrl
        String identifying the browser connection.

    .OUTPUTS
        Zero or more private cookie objects.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserCookieJar -Syntax
    #>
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
    <#
    .SYNOPSIS
        Finds the first matching nonempty cookie value.

    .DESCRIPTION
        Preserves input order and applies the optional domain filter. The result must stay out of
        diagnostics.

    .PARAMETER Cookies
        Object array of cookie records in selection order.

    .PARAMETER Name
        String naming the requested record.

    .PARAMETER DomainLike
        Optional string containing a domain wildcard pattern.

    .OUTPUTS
        The matched value in its original type, or null if absent.

    .EXAMPLE
        Get-Command -Name Get-M365BrowserCookieValue -Syntax
    #>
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
    <#
    .SYNOPSIS
        Builds an in-memory portal request session.

    .DESCRIPTION
        Includes only recognized records. Incomplete required state yields null so callers never
        receive a partially initialized session.

    .PARAMETER Cookies
        Object array of private browser cookie records.

    .PARAMETER UserAgent
        Optional string overriding the session's client identification.

    .OUTPUTS
        Microsoft.PowerShell.Commands.WebRequestSession or null.

    .EXAMPLE
        Get-Command -Name New-M365BrowserPortalWebSession -Syntax
    #>
    [OutputType([Microsoft.PowerShell.Commands.WebRequestSession])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Private helper that creates an in-memory WebRequestSession only.')]
    [CmdletBinding()]
    param(
        [object[]]$Cookies,

        [string]$UserAgent
    )

    # The portal bootstrap can initialize an Ajax session after authentication.
    $requiredCookieNames = 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie'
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
        $arguments = Get-M365BrowserLaunchArgumentList -Browser $browser -UsePrivateSession:$profileConfiguration.UsePrivateSession -DebugPort $debugPort -ProfileDirectory $profileDirectory -StartUrl 'about:blank' -UserAgent $UserAgent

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
        $browserWebSocketUrl = Get-M365BrowserDebuggerUrl -Port $debugPort -WebSocketUrl $versionInfo.webSocketDebuggerUrl
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $selectedPortalWebSession = $null
        $lastObservedTargetDescription = $null
        $signInTargetId = Open-M365BrowserSignInTab -BrowserWebSocketUrl $browserWebSocketUrl -StartUrl $startUrl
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
