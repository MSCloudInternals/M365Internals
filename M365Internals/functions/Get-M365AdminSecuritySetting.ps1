function Get-M365AdminSecuritySetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center security settings.

    .DESCRIPTION
        Reads security-related settings payloads across the admin center security surfaces.

    .PARAMETER Name
        The security settings payload to retrieve. CloudAppDiscoveryUploadedStreams
        lists configured feeds. CloudAppDiscoveryAggregatedAppsDetails reads app details
        for one feed over the fixed 90-day period. Both preserve the first response
        envelope without following next links.

    .PARAMETER StreamId
        Unencoded uploaded stream identifier. Required only for CloudAppDiscoveryAggregatedAppsDetails.

    .PARAMETER Filter
        Optional OData expression for CloudAppDiscoveryAggregatedAppsDetails.
        Supply the unencoded expression without the $filter prefix.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw security settings payload for the selected section.

    .PARAMETER RawJson
        Returns the raw security settings payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminSecuritySetting -Name MultiFactorAuth

        Retrieves the multi-factor authentication settings payload.

    .EXAMPLE
        Get-M365AdminSecuritySetting -Name CloudAppDiscoveryUploadedStreams -Force

        Retrieves the latest first page without using the cache. Check each entry in
        value for lastDataReceivedDateTime, which can be null.

    .EXAMPLE
        Get-M365AdminSecuritySetting -Name CloudAppDiscoveryAggregatedAppsDetails -StreamId $streamId

        Retrieves the first page of 90-day aggregated app details for one uploaded stream.

    .OUTPUTS
        Object
        Returns the selected security settings payload.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Mandatory, Position = 0)]
        [ValidateSet('ActivityBasedTimeout', 'BaselineSecurityMode', 'BingDataCollection', 'CloudAppDiscoveryAggregatedAppsDetails', 'CloudAppDiscoveryUploadedStreams', 'CustomerLockbox', 'DataAccess', 'GuestUserPolicy', 'HelpAndSupportQueryCollection', 'IdleSessionTimeout', 'MicrosoftGraphDataConnectApplications', 'MultiFactorAuth', 'NamePronunciation', 'O365GuestUser', 'PasswordExpirationPolicy', 'PasswordPolicy', 'PrivacyPolicy', 'PrivacyProfile', 'PrivilegedAccess', 'Pronouns', 'SecurityDefaults', 'SecuritySettings', 'SecuritySettingsOptIn', 'SecuritySettingsStatus', 'SelfServicePasswordReset', 'Sharing', 'TenantLockbox')]
        [string]$Name,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson,

        [ValidateNotNullOrWhiteSpace()]
        [ValidateScript({ $_ -eq $_.Trim() -and $_ -notin '.', '..' -and $_ -notmatch '[/\\%?#\p{Cc}]' })]
        [string]$StreamId,

        [ValidateNotNullOrWhiteSpace()]
        [ValidatePattern('\A[^\p{Cc}]+\z')]
        [string]$Filter
    )

    process {
        function Add-SecuritySettingTypeName {
            param(
                [Parameter(Mandatory)]
                $InputObject,

                [Parameter(Mandatory)]
                [string]$SectionName
            )

            if ($InputObject -and ($InputObject.PSObject.TypeNames -notcontains 'M365Admin.UnavailableResult')) {
                $InputObject = Add-M365TypeName -InputObject $InputObject -TypeName ("M365Admin.SecuritySetting.{0}" -f $SectionName)
            }

            return $InputObject
        }

        $isAggregatedApps = $Name -eq 'CloudAppDiscoveryAggregatedAppsDetails'
        if ($isAggregatedApps -and -not $StreamId) {
            throw 'StreamId is required for CloudAppDiscoveryAggregatedAppsDetails.'
        }
        if (-not $isAggregatedApps -and ($StreamId -or $Filter)) {
            throw 'StreamId and Filter are supported only for CloudAppDiscoveryAggregatedAppsDetails.'
        }

        if ($Name -in @('NamePronunciation', 'Pronouns')) {
            $tenantId = Get-M365PortalTenantId
            $path = if ($Name -eq 'NamePronunciation') {
                "/fd/peopleadminservice/{0}/settings/namePronunciation" -f $tenantId
            }
            else {
                "/fd/peopleadminservice/{0}/settings/pronouns" -f $tenantId
            }

            $result = Get-M365AdminPortalData -Path $path -CacheKey "M365AdminSecuritySetting:$Name" -Force:$Force
            $result = Add-SecuritySettingTypeName -InputObject $result -SectionName $Name
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        $path = switch ($Name) {
            'ActivityBasedTimeout' { '/admin/api/settings/security/activitybasedtimeout' }
            'BaselineSecurityMode' { '/admin/api/identitysecurity/securitydefaults' }
            'BingDataCollection' { '/admin/api/settings/security/bingdatacollection' }
            'CloudAppDiscoveryAggregatedAppsDetails' {
                "/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams/{0}/microsoft.graph.security.aggregatedAppsDetails(period=duration'P90D')" -f [uri]::EscapeDataString($StreamId)
            }
            'CloudAppDiscoveryUploadedStreams' { '/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams' }
            'CustomerLockbox' { '/admin/api/Settings/security/tenantLockbox' }
            'DataAccess' { '/admin/api/settings/security/dataaccess' }
            'GuestUserPolicy' { '/admin/api/Settings/security/guestUserPolicy' }
            'HelpAndSupportQueryCollection' { '/admin/api/settings/security/bingdatacollection' }
            'IdleSessionTimeout' { '/admin/api/settings/security/activitybasedtimeout' }
            'MicrosoftGraphDataConnectApplications' { '/admin/api/settings/apps/o365dataplan' }
            'MultiFactorAuth' { '/admin/api/settings/security/multifactorauth' }
            'O365GuestUser' { '/admin/api/settings/security/o365guestuser' }
            'PasswordExpirationPolicy' { '/admin/api/Settings/security/passwordpolicy' }
            'PasswordPolicy' { '/admin/api/Settings/security/passwordpolicy' }
            'PrivacyPolicy' { '/admin/api/Settings/security/privacypolicy' }
            'PrivacyProfile' { '/admin/api/Settings/security/privacypolicy' }
            'PrivilegedAccess' { '/admin/api/Settings/security/tenantLockbox' }
            'SecurityDefaults' { '/admin/api/identitysecurity/securitydefaults' }
            'SecuritySettings' { '/admin/api/securitysettings/settings' }
            'SecuritySettingsStatus' { '/admin/api/securitysettings/settings/status' }
            'SecuritySettingsOptIn' { '/admin/api/securitysettings/optIn' }
            'SelfServicePasswordReset' { '/admin/api/tenant/AADLink' }
            'Sharing' { '/admin/api/Settings/security/guestUserPolicy' }
            'TenantLockbox' { '/admin/api/Settings/security/tenantLockbox' }
        }

        $isUploadedStreams = $Name -eq 'CloudAppDiscoveryUploadedStreams'
        $sectionName = if ($isUploadedStreams) {
            'CloudAppDiscoveryUploadedStreams'
        }
        elseif ($isAggregatedApps) {
            'CloudAppDiscoveryAggregatedAppsDetails'
        }
        else {
            $Name
        }
        $cacheKey = "M365AdminSecuritySetting:$sectionName"
        if ($isAggregatedApps) {
            if ($Filter) {
                $path += '?$filter={0}' -f [uri]::EscapeDataString($Filter)
            }
            $pathBytes = [Text.Encoding]::UTF8.GetBytes($path)
            $cacheKey += ':' + [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($pathBytes))
        }
        $result = Get-M365AdminPortalData -Path $path -Method Get -CacheKey $cacheKey -Force:$Force
        if ($isUploadedStreams -or $isAggregatedApps) {
            if ($Raw -or $RawJson -or $null -eq $result) {
                return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
            }
            # Keep the cached envelope unchanged when adding the default type name.
            $result = $result.PSObject.Copy()
        }
        $result = Add-SecuritySettingTypeName -InputObject $result -SectionName $sectionName
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}
