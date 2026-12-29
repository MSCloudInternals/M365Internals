$script:m365SettingsReadbackContext = $null

function Get-M365AdminSettingSection {
    <#
    .SYNOPSIS
        Reads one settings section from the admin portal.

    .DESCRIPTION
        Uses the getter's cache prefix and section name to read the selected path.
        Returns a tenant-specific unavailable result only when the read yields null.
        Portal errors propagate to the caller.

    .PARAMETER Name
        Section name used in the cache key and unavailable result.

    .PARAMETER Path
        Portal-relative endpoint selected by the getter.

    .PARAMETER CacheKeyPrefix
        Getter-specific prefix placed before the colon and section name.

    .PARAMETER UnavailableDescription
        Description to return when the portal supplies no payload.

    .PARAMETER Headers
        Optional context headers for the selected endpoint.

    .PARAMETER Force
        Bypasses the cached response for this section.

    .EXAMPLE
        Get-M365AdminSettingSection -Name Profile -Path '/admin/api/Settings/company/profile' -CacheKeyPrefix M365AdminCompanySetting -UnavailableDescription 'No company profile was returned.'

        Reads the company profile using the M365AdminCompanySetting:Profile cache key.

    .OUTPUTS
        System.Object
        The portal payload or an M365Admin.UnavailableResult for a null response.
    #>
    [CmdletBinding()]
    [OutputType([object])]
    param (
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$CacheKeyPrefix,

        [Parameter(Mandatory)]
        [string]$UnavailableDescription,

        [Parameter()]
        [hashtable]$Headers,

        [Parameter()]
        [switch]$Force
    )

    $request = @{
        CacheKey = "${CacheKeyPrefix}:$Name"
        Force    = $Force
    }
    if ($PSBoundParameters.ContainsKey('Headers')) {
        $request.Headers = $Headers
    }

    $result = Get-M365AdminPortalData -Path $Path @request
    if ($null -ne $result) {
        return $result
    }

    return New-M365AdminUnavailableResult -Name $Name -Description $UnavailableDescription -Reason 'TenantSpecific'
}

function Get-M365AdminSettingDefinition {
    <#
    .SYNOPSIS
        Resolves a Company, People, or Security setting endpoint.

    .DESCRIPTION
        Returns the route and the write method for writable settings. Company
        definitions also supply the canonical name used for output and caching.
        Public commands validate which selectors they accept.

    .PARAMETER Name
        Setting selector accepted by the calling command.

    .PARAMETER TenantId
        Tenant identifier used by People admin service routes.

    .EXAMPLE
        Get-M365AdminSettingDefinition -Name CustomThemes
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param (
        [Parameter(Mandatory)]
        [string]$Name,

        [string]$TenantId
    )

    switch ($Name) {
        { $_ -in 'Theme', 'CustomThemes' } { @{ Name = 'Theme'; Path = '/admin/api/Settings/company/theme/v2'; Method = 'Put' } }
        { $_ -in 'Tile', 'CustomTilesForApps' } { @{ Name = 'Tile'; Path = '/admin/api/Settings/company/tile'; Method = 'Post' } }
        { $_ -in 'HelpDesk', 'HelpDeskInformation' } { @{ Name = 'HelpDesk'; Path = '/admin/api/Settings/company/helpdesk'; Method = 'Post' } }
        { $_ -in 'Profile', 'OrganizationInformation' } { @{ Name = 'Profile'; Path = '/admin/api/Settings/company/profile'; Method = 'Post' } }
        { $_ -in 'ReleaseTrack', 'ReleasePreferences' } { @{ Name = 'ReleaseTrack'; Path = '/admin/api/Settings/company/releasetrack'; Method = 'Post' } }
        { $_ -in 'SendFromAddress', 'SendEmailNotificationsFromYourDomain' } { @{ Name = 'SendFromAddress'; Path = '/admin/api/Settings/company/sendfromaddress'; Method = 'Post' } }
        'SupportIntegration' { @{ Name = 'SupportIntegration'; Path = '/admin/api/supportRepository/my' } }
        'SharePointSiteCreationSources' { @{ Name = 'SharePointSiteCreationSources'; Path = '/_api/SPO.Tenant/GetSPOSiteCreationSources' } }
        'SharePointInternalTenantSettings' {
            @{ Name = 'SharePointInternalTenantSettings'; Path = '/_api/SPOInternalUseOnly.Tenant?$select=DefaultSharingLinkType,DefaultLinkPermission,MajorVersionLimit,ExpireVersionsAfterDays' }
        }

        'ProfileCardProperties' { @{ Path = '/fd/peopleadminservice/{0}/profilecard/properties' -f $TenantId } }
        'ConnectorProperties' { @{ Path = '/fd/peopleadminservice/{0}/connectorProperties' -f $TenantId } }
        'NamePronunciation' { @{ Path = '/fd/peopleadminservice/{0}/settings/namePronunciation' -f $TenantId; Method = 'Patch' } }
        'Pronouns' { @{ Path = '/fd/peopleadminservice/{0}/settings/pronouns' -f $TenantId; Method = 'Patch' } }

        { $_ -in 'ActivityBasedTimeout', 'IdleSessionTimeout' } { @{ Path = '/admin/api/settings/security/activitybasedtimeout' } }
        { $_ -in 'BaselineSecurityMode', 'SecurityDefaults' } { @{ Path = '/admin/api/identitysecurity/securitydefaults'; Method = 'Patch' } }
        { $_ -in 'BingDataCollection', 'HelpAndSupportQueryCollection' } { @{ Path = '/admin/api/settings/security/bingdatacollection'; Method = 'Post' } }
        { $_ -in 'CustomerLockbox', 'PrivilegedAccess', 'TenantLockbox' } { @{ Path = '/admin/api/Settings/security/tenantLockbox'; Method = 'Post' } }
        'DataAccess' { @{ Path = '/admin/api/settings/security/dataaccess'; Method = 'Post' } }
        { $_ -in 'GuestUserPolicy', 'Sharing' } { @{ Path = '/admin/api/Settings/security/guestUserPolicy'; Method = 'Post' } }
        'MicrosoftGraphDataConnectApplications' { @{ Path = '/admin/api/settings/apps/o365dataplan' } }
        'MultiFactorAuth' { @{ Path = '/admin/api/settings/security/multifactorauth' } }
        'O365GuestUser' { @{ Path = '/admin/api/settings/security/o365guestuser'; Method = 'Post' } }
        { $_ -in 'PasswordExpirationPolicy', 'PasswordPolicy' } { @{ Path = '/admin/api/Settings/security/passwordpolicy'; Method = 'Post' } }
        { $_ -in 'PrivacyPolicy', 'PrivacyProfile' } { @{ Path = '/admin/api/Settings/security/privacypolicy'; Method = 'Post' } }
        'SecuritySettings' { @{ Path = '/admin/api/securitysettings/settings' } }
        'SecuritySettingsStatus' { @{ Path = '/admin/api/securitysettings/settings/status' } }
        'SecuritySettingsOptIn' { @{ Path = '/admin/api/securitysettings/optIn' } }
        'SelfServicePasswordReset' { @{ Path = '/admin/api/tenant/AADLink' } }
    }
}

function Get-M365AdminSettingsWritePayload {
    <#
    .SYNOPSIS
        Prepares a full-document settings update.

    .DESCRIPTION
        Reads the uncached baseline, verifies the captured connection, and merges
        the requested values into the original JSON object.

    .PARAMETER Path
        Portal-relative path for the baseline read.

    .PARAMETER ExpectedConnection
        Generation and tenant captured before resolving the path.

    .PARAMETER Settings
        Values to overlay onto the baseline.

    .EXAMPLE
        Get-M365AdminSettingsWritePayload -Path $path -ExpectedConnection $writeContext -Settings @{ Enabled = $true }
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [hashtable]$ExpectedConnection,

        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    $currentSettings = Get-M365AdminSettingsWriteBaseline -Path $Path
    Assert-M365PortalConnectionGeneration @ExpectedConnection
    Merge-M365AdminSettingsPayload -CurrentSettings $currentSettings -Settings $Settings
}

function Get-M365AdminSettingsWriteContext {
    <#
    .SYNOPSIS
        Captures the portal identity before resolving tenant paths or reading settings.

    .DESCRIPTION
        Returns the connection generation and tenant identifier in a hashtable.
        Throws if either is missing.

    .EXAMPLE
        $context = Get-M365AdminSettingsWriteContext
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param ()

    # Refresh can rebuild the connection object without replacing the session.
    $context = @{
        Generation = $script:m365PortalConnectionGeneration
        TenantId   = $script:m365PortalConnection.TenantId
    }
    if (-not $context.Generation -or [string]::IsNullOrWhiteSpace($context.TenantId)) {
        throw 'No active Microsoft 365 admin portal tenant is available. Run Connect-M365Portal first.'
    }
    return $context
}

function Get-M365AdminSettingsWriteBaseline {
    <#
    .SYNOPSIS
        Reads the original response shape for a full-document settings write.

    .DESCRIPTION
        Returns the uncached settings response without unwrapping single-element arrays.

    .PARAMETER Path
        Relative portal path for the settings document.

    .PARAMETER Headers
        Optional headers for the baseline read.

    .EXAMPLE
        $readBaseline = { Get-M365AdminSettingsWriteBaseline -Path $samplePath }
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter()]
        [hashtable]$Headers
    )

    Update-M365PortalConnectionSettings

    # Preserve the response shape so even a one-element array is rejected by the setter.
    # Keep the baseline out of the public cache while the write is being prepared.
    $result = Invoke-M365PortalRequest -Uri "https://admin.cloud.microsoft$Path" -Method Get -Headers $Headers -PreserveJsonArray -DateKind String -ErrorAction Stop
    $PSCmdlet.WriteObject($result, $false)
}

function Merge-M365AdminSettingsPayload {
    <#
    .SYNOPSIS
        Merges updated setting values into an existing admin-center payload.

    .DESCRIPTION
        Creates a mutable copy of an existing admin-center settings payload and overlays the
        provided key-value pairs so the resulting object can be sent back to the admin center.

    .PARAMETER CurrentSettings
        The current admin-center payload read from the portal.

    .PARAMETER Settings
        The setting values to overlay onto the current payload.

    .EXAMPLE
        Merge-M365AdminSettingsPayload -CurrentSettings $current -Settings @{ Enabled = $true }

        Returns a mutable payload with the `Enabled` property updated.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory payload only.')]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [AllowNull()]
        $CurrentSettings,

        [Parameter(Mandatory)]
        [hashtable]$Settings
    )

    process {
        if ($null -eq $CurrentSettings) {
            throw 'The current settings payload was null.'
        }

        if ($CurrentSettings.PSObject.TypeNames -contains 'M365Admin.UnavailableResult') {
            $message = "Cannot update unavailable settings payload '$($CurrentSettings.Name)'. $($CurrentSettings.Description)"

            if (($CurrentSettings.PSObject.Properties.Name -contains 'SuggestedAction') -and -not [string]::IsNullOrWhiteSpace([string]$CurrentSettings.SuggestedAction)) {
                $message = "{0} {1}" -f $message, $CurrentSettings.SuggestedAction
            }

            throw $message
        }

        if ($Settings.Count -eq 0) {
            throw 'At least one setting value must be provided.'
        }

        if ($CurrentSettings.PSObject.BaseObject -isnot [System.Management.Automation.PSCustomObject] -and $CurrentSettings -isnot [System.Collections.IDictionary]) {
            throw 'The current settings payload must be a JSON object.'
        }

        $body = ConvertTo-Json -InputObject $CurrentSettings -Depth 30 -WarningAction Stop -ErrorAction Stop |
            ConvertFrom-Json -Depth 30 -DateKind String -NoEnumerate -ErrorAction Stop
        if ($body.PSObject.BaseObject -isnot [System.Management.Automation.PSCustomObject]) {
            throw 'The current settings payload must serialize to a JSON object.'
        }

        foreach ($settingEntry in @($Settings.GetEnumerator())) {
            if ($body.PSObject.Properties.Name -contains $settingEntry.Key) {
                $body.($settingEntry.Key) = $settingEntry.Value
            }
            else {
                Add-Member -InputObject $body -NotePropertyName $settingEntry.Key -NotePropertyValue $settingEntry.Value -Force
            }
        }

        return $body
    }
}

function Assert-M365AdminSettingsReadback {
    <#
    .SYNOPSIS
        Stops a readback request when its effective session cannot be verified.

    .DESCRIPTION
        Marks the readback as skipped and throws if the request cannot be tied to the original write.

    .PARAMETER Context
        Readback state captured for the write.

    .PARAMETER Uri
        Optional request URI for tenant checks.

    .PARAMETER Headers
        Request headers to check for an explicit cookie override.

    .PARAMETER WebSession
        Request session to compare with the captured and current references.

    .EXAMPLE
        Assert-M365AdminSettingsReadback -Context $sampleContext
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [hashtable]$Context,

        [uri]$Uri,

        [hashtable]$Headers,

        [Microsoft.PowerShell.Commands.WebRequestSession]$WebSession = $script:m365PortalSession
    )

    if ($Context.Skipped -or -not $WebSession -or
        -not [object]::ReferenceEquals($WebSession, $Context.WebSession) -or
        -not [object]::ReferenceEquals($WebSession, $script:m365PortalSession) -or
        -not (Test-M365PortalConnectionGeneration -Generation $Context.Generation -TenantId $Context.TenantId) -or
        ($Headers -and $Headers.PSBase.Keys -contains 'Cookie') -or $WebSession.Headers.PSBase.Keys -contains 'Cookie' -or
        ($Uri -and (Test-M365PortalRequestTenantConflict -CookieContainer $WebSession.Cookies -Uri $Uri -TenantId $Context.TenantId))) {
        $Context.Skipped = $true
        throw 'Settings readback skipped because the effective Microsoft 365 admin portal connection could not be verified.'
    }
}

function Invoke-M365AdminSettingsReadback {
    <#
    .SYNOPSIS
        Runs settings readback under the identity that performed the write.

    .DESCRIPTION
        Returns the readback output when verification succeeds.
        If a guard skips the readback, returns the supplied write result instead.

    .PARAMETER ExpectedConnection
        Generation and tenant captured for the write.

    .PARAMETER RequestPath
        Relative paths to check before running the readback.

    .PARAMETER Readback
        Script block that reads the updated settings.

    .PARAMETER WriteResult
        Optional fallback result when readback is skipped.

    .EXAMPLE
        Invoke-M365AdminSettingsReadback -ExpectedConnection $sampleContext -RequestPath '/sample' -Readback { $sampleSettings }
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [hashtable]$ExpectedConnection,

        [Parameter(Mandatory)]
        [string[]]$RequestPath,

        [Parameter(Mandatory)]
        [scriptblock]$Readback,

        $WriteResult
    )

    $readbackContext = @{
        Generation = $ExpectedConnection.Generation
        TenantId   = $ExpectedConnection.TenantId
        WebSession = $script:m365PortalSession
        Skipped    = $false
    }

    if (Test-M365PortalConnectionGeneration @ExpectedConnection -RequestPath $RequestPath) {
        $previousContext = $script:m365SettingsReadbackContext
        $script:m365SettingsReadbackContext = $readbackContext
        try {
            $items = @(& $Readback)
        }
        catch {
            if (-not $readbackContext.Skipped) {
                throw
            }
        }
        finally {
            $script:m365SettingsReadbackContext = $previousContext
        }

        # A getter can handle an individual request failure. Discard all readback output if a guard blocked any request.
        if (-not $readbackContext.Skipped) {
            foreach ($item in $items) {
                $PSCmdlet.WriteObject($item, $false)
            }
            return
        }
    }

    if ($null -ne $WriteResult) {
        $PSCmdlet.WriteObject($WriteResult, $false)
    }
}

function Get-M365AdminAppSettingPath {
    <#
    .SYNOPSIS
        Resolves the admin-center path for an app setting name.

    .DESCRIPTION
        Maps app settings and user-owned app settings to their admin center paths.
        Each public command validates its own supported names.

    .PARAMETER Name
        The app setting name to resolve.

    .EXAMPLE
        Get-M365AdminAppSettingPath -Name Bookings

        Returns the Bookings app settings endpoint path.
    #>
    [OutputType([string])]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('AutoClaimPolicy', 'Bookings', 'Briefing', 'Calendar', 'CalendarSharing', 'Cortana', 'DirectorySynchronization', 'Dynamics365ConnectionGraph', 'Dynamics365CustomerVoice', 'Dynamics365SalesInsights', 'DynamicsCrm', 'EndUserCommunications', 'InAppPurchasesAllowed', 'Learning', 'LoopPolicy', 'Mail', 'Microsoft365Groups', 'Microsoft365OnTheWeb', 'MicrosoftCommunicationToUsers', 'MicrosoftForms', 'MicrosoftGraphDataConnect', 'MicrosoftLoop', 'MicrosoftTeams', 'O365DataPlan', 'OfficeForms', 'OfficeFormsPro', 'OfficeOnline', 'OfficeOnTheWebPolicies', 'OfficeScripts', 'Planner', 'Project', 'SharePoint', 'SitesSharing', 'SkypeTeams', 'Store', 'StoreAccess', 'Sway', 'TeamsProvisioningCustomization', 'ToDo', 'UserOwnedAppsAndServices', 'UserSoftware', 'VivaLearning', 'Whiteboard')]
        [string]$Name
    )

    process {
        switch ($Name) {
            'AutoClaimPolicy' { '/fd/m365licensing/v1/policies/autoclaim' }
            'Bookings' { '/admin/api/settings/apps/bookings' }
            'Briefing' { '/admin/api/settings/apps/briefing' }
            'Calendar' { '/admin/api/settings/apps/calendarsharing' }
            'CalendarSharing' { '/admin/api/settings/apps/calendarsharing' }
            'Cortana' { '/admin/api/settings/apps/cortana' }
            'DirectorySynchronization' { '/admin/api/settings/apps/dirsync' }
            'Dynamics365ConnectionGraph' { '/admin/api/settings/apps/dcg' }
            'Dynamics365CustomerVoice' { '/admin/api/settings/apps/officeformspro' }
            'Dynamics365SalesInsights' { '/admin/api/settings/apps/dci' }
            'DynamicsCrm' { '/admin/api/settings/apps/dynamicscrm' }
            'EndUserCommunications' { '/admin/api/settings/apps/EndUserCommunications' }
            'MicrosoftCommunicationToUsers' { '/admin/api/settings/apps/EndUserCommunications' }
            'InAppPurchasesAllowed' { '/admin/api/storesettings/iwpurchaseallowed' }
            'Learning' { '/admin/api/settings/apps/learning' }
            'LoopPolicy' { '/admin/api/settings/apps/looppolicy' }
            'MicrosoftLoop' { '/admin/api/settings/apps/looppolicy' }
            'Mail' { '/admin/api/settings/apps/mail' }
            'Microsoft365Groups' { '/admin/api/settings/apps/m365groups' }
            'Microsoft365OnTheWeb' { '/admin/api/settings/apps/officeonline' }
            'MicrosoftForms' { '/admin/api/settings/apps/officeforms' }
            'MicrosoftGraphDataConnect' { '/admin/api/settings/apps/o365dataplan' }
            'O365DataPlan' { '/admin/api/settings/apps/o365dataplan' }
            'OfficeForms' { '/admin/api/settings/apps/officeforms' }
            'OfficeFormsPro' { '/admin/api/settings/apps/officeformspro' }
            'OfficeOnline' { '/admin/api/settings/apps/officeonline' }
            'OfficeOnTheWebPolicies' { '/fd/ocps/user/v1.0/web/policies' }
            'OfficeScripts' { '/admin/api/settings/apps/officescripts' }
            'Planner' { '/admin/api/settings/apps/planner' }
            'Project' { '/admin/api/settings/apps/projectonline' }
            'SharePoint' { '/admin/api/settings/apps/sitessharing' }
            'SitesSharing' { '/admin/api/settings/apps/sitessharing' }
            'MicrosoftTeams' { '/admin/api/settings/apps/skypeteams' }
            'SkypeTeams' { '/admin/api/settings/apps/skypeteams' }
            'TeamsProvisioningCustomization' { '/admin/api/TeamsProvisioning/Customization' }
            'ToDo' { '/admin/api/settings/apps/todo' }
            'UserOwnedAppsAndServices' { '/admin/api/settings/apps/userownedapps' }
            { $_ -in 'Store', 'StoreAccess' } { '/admin/api/settings/apps/store' }
            'Sway' { '/admin/api/settings/apps/Sway' }
            'UserSoftware' { '/admin/api/settings/apps/usersoftware' }
            'VivaLearning' { '/admin/api/settings/apps/learning' }
            'Whiteboard' { '/admin/api/settings/apps/whiteboard' }
        }
    }
}

function Invoke-M365AdminSettingsWrite {
    <#
    .SYNOPSIS
        Writes a merged settings document after the public setter confirms the change.

    .DESCRIPTION
        Verifies the connection captured before the baseline read and submits the document
        using that connection. A failed write stops processing. After a successful write,
        clears the original tenant's cache before any requested readback.

    .PARAMETER Path
        Portal-relative path used for the write and the readback connection check.

    .PARAMETER Method
        HTTP method selected by the setter for this endpoint.

    .PARAMETER Body
        Complete settings document prepared from the validated baseline and requested changes.

    .PARAMETER ExpectedConnection
        Connection generation and tenant identifier captured before reading the baseline.

    .PARAMETER PassThru
        Returns refreshed settings when the original connection can be verified.
        If verification skips readback, returns the write response instead.

    .PARAMETER Readback
        Script block that calls the corresponding getter with Force to bypass the cache.

    .EXAMPLE
        Invoke-M365AdminSettingsWrite -Path $path -Method Post -Body $body -ExpectedConnection $writeContext -PassThru -Readback {
            Get-M365AdminCopilotPinPolicy -Force
        }

        Submits a confirmed pin policy update and requests the refreshed policy.

    .INPUTS
        None

    .OUTPUTS
        System.Object
        Returns the write response or the requested readback output. An array response
        remains a single pipeline object. A null write response produces no write output.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [ValidateSet('Post', 'Put', 'Patch')]
        [string]$Method,

        [Parameter(Mandatory)]
        $Body,

        [Parameter(Mandatory)]
        [hashtable]$ExpectedConnection,

        [switch]$PassThru,

        [Parameter(Mandatory)]
        [scriptblock]$Readback
    )

    Assert-M365PortalConnectionGeneration @ExpectedConnection
    $result = Invoke-M365AdminRestMethod -Path $Path -Method $Method -Body $Body -ExpectedConnection $ExpectedConnection -ErrorAction Stop
    Clear-M365Cache -TenantId $ExpectedConnection.TenantId

    if ($PassThru) {
        return Invoke-M365AdminSettingsReadback -ExpectedConnection $ExpectedConnection -RequestPath $Path -WriteResult $result -Readback $Readback
    }

    if ($null -ne $result) {
        $PSCmdlet.WriteObject($result, $false)
    }
}
