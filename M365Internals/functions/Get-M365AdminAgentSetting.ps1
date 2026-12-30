function Get-M365AdminAgentSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Agents settings data.

    .DESCRIPTION
        Reads the Agents > Settings payloads, including allowed agent types, sharing, templates,
        and user access configuration. Select EligibilityConfig or ManagementPreferences to read
        the corresponding configuration used by the Agent map.

    .PARAMETER Name
        The settings payload or group to retrieve. ManagementPreferences returns no output when
        the service returns no content.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the underlying shared or leaf payload bundle for the selected page composition
        when it makes sense to do so.

    .PARAMETER RawJson
        Returns the raw payload for the selected page composition serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminAgentSetting

        Retrieves the primary Agents settings payload set.

    .EXAMPLE
        Get-M365AdminAgentSetting -Raw

        Retrieves the underlying shared settings payload and templates payload bundle without
        reducing it to the default page-oriented view.

    .OUTPUTS
        Object
        Returns the selected Agents settings payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('All', 'AllowedAgentTypes', 'EligibilityConfig', 'ManagementPreferences', 'Sharing', 'Templates', 'UserAccess')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        function Get-AgentSettingsData {
            Get-M365AdminPortalData -Path '/fd/addins/api/v2/settings?keys=MetaOSCopilotExtensibilitySettings,AreFirstPartyAppsAllowed,AreThirdPartyAppsAllowed,AreLOBAppsAllowed,AdminRoles,AllowOrgWideSharing' -CacheKey 'M365AdminAgentSetting:Settings' -Force:$Force
        }

        function Get-GroupedAgentSettingsData {
            if ($sharedSettings.ContainsKey('Payload')) {
                return Copy-M365CacheValue -Value $sharedSettings.Payload
            }

            $payload = Get-AgentSettingsData
            if ($null -ne $payload) {
                $sharedSettings.Payload = $payload
            }

            return $payload
        }

        function Get-AgentSettingResult {
            param (
                [Parameter(Mandatory)]
                [string]$ResultName,

                [Parameter(Mandatory)]
                [scriptblock]$ScriptBlock
            )

            try {
                $result = & $ScriptBlock
                if ($null -ne $result) {
                    return $result
                }

                New-M365AdminUnavailableResult -Name $ResultName -Description 'The Agents settings endpoint returned no data for this section in the current tenant.' -Reason 'TenantSpecific'
            }
            catch {
                if ($_.FullyQualifiedErrorId -eq 'M365CacheReadConnectionChanged') { throw }
                New-M365AdminUnavailableResultFromError -Name $ResultName -Area 'Agents settings section' -DefaultDescription 'The Agents settings endpoint failed during direct retrieval. The portal may be returning a transient error for this section.' -DefaultReason 'Transient' -ErrorMessage $_.Exception.Message
            }
        }

        function Get-TemplatesPayload {
            $result = [pscustomobject]@{
                Templates                = Get-AgentSettingResult -ResultName 'Templates' -ScriptBlock { Get-M365AdminPortalData -Path '/admin/api/agenttemplates/getagenttemplates' -CacheKey 'M365AdminAgentSetting:Templates' -Force:$Force }
                Policies                 = Get-AgentSettingResult -ResultName 'Policies' -ScriptBlock { Get-M365AdminPortalData -Path '/admin/api/agenttemplates/getpolicies?expand=true' -CacheKey 'M365AdminAgentSetting:TemplatePolicies' -Force:$Force }
                BillingAccounts          = Get-AgentSettingResult -ResultName 'BillingAccounts' -ScriptBlock { Get-M365AdminPortalData -Path '/admin/api/tenant/billingAccountsWithShell' -CacheKey 'M365AdminAgentSetting:TemplateBillingAccounts' -Force:$Force }
                AutoQuotaEnabled         = Get-AgentSettingResult -ResultName 'AutoQuotaEnabled' -ScriptBlock { Get-M365AdminPortalData -Path '/_api/SPOInternalUseOnly.TenantAdminSettings/AutoQuotaEnabled' -CacheKey 'M365AdminAgentSetting:AutoQuotaEnabled' -Force:$Force }
                CustomViewFilterDefaults = Get-AgentSettingResult -ResultName 'CustomViewFilterDefaults' -ScriptBlock { Get-M365AdminPortalData -Path '/admin/api/tenant/customviewfilterdefaults' -CacheKey 'M365AdminAgentSetting:CustomViewFilterDefaults' -Force:$Force }
                UserRoles                = Get-AgentSettingResult -ResultName 'UserRoles' -ScriptBlock { Invoke-M365AdminRestMethod -Path '/admin/api/users/getuserroles' -Method Post -Body @{} }
            }

            return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting.Templates'
        }

        function Get-AllRawPayload {
            $result = [pscustomobject]@{
                SharedSettings = Get-AgentSettingsData
                Templates      = Get-TemplatesPayload
            }

            return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting.Raw'
        }

        function ConvertTo-AgentSettingView {
            param ([string]$ViewName, [object]$Settings)

            switch ($ViewName) {
                'AllowedAgentTypes' {
                    $result = [pscustomobject]@{
                        AllowMicrosoftBuiltAgents = $settings.settings.areFirstPartyAppsAllowed
                        AllowExternalPublisherAgents = $settings.settings.areThirdPartyAppsAllowed
                        AllowOrgBuiltAgents = $settings.settings.areLOBAppsAllowed
                        RequiredAdminRoles = @($settings.settings.adminRoles ?? @())
                        Extensibility = $settings.settings.metaOSCopilotExtensibilitySettings
                        RawSettings = $settings
                    }

                    return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting.AllowedAgentTypes'
                }
                'Sharing' {
                    $result = [pscustomobject]@{
                        IsSettingApplicable = $settings.settings.allowOrgWideSharing.isSettingApplicable
                        AssignmentCategory = $settings.settings.allowOrgWideSharing.userAssignmentCategory
                        Members = @($settings.settings.allowOrgWideSharing.members ?? @())
                        RawSettings = $settings
                    }

                    return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting.Sharing'
                }
                'UserAccess' {
                    $result = [pscustomobject]@{
                        IsApplicable = $settings.settings.metaOSCopilotExtensibilitySettings.isCopilotExtensibilityApplicable
                        AssignmentCategory = $settings.settings.metaOSCopilotExtensibilitySettings.userAssignmentCategory
                        Members = @($settings.settings.metaOSCopilotExtensibilitySettings.members ?? @())
                        RawSettings = $settings
                    }

                    return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting.UserAccess'
                }
            }
        }

        switch ($Name) {
            'All' {
                $generation = $script:m365PortalConnectionGeneration
                if ($Raw -or $RawJson) {
                    $result = Get-AllRawPayload
                }
                else {
                    $sharedSettings = @{}
                    $result = [pscustomobject]@{
                        AllowedAgentTypes = ConvertTo-AgentSettingView -ViewName AllowedAgentTypes -Settings (Get-GroupedAgentSettingsData)
                        Sharing           = ConvertTo-AgentSettingView -ViewName Sharing -Settings (Get-GroupedAgentSettingsData)
                        Templates         = Get-TemplatesPayload
                        UserAccess        = ConvertTo-AgentSettingView -ViewName UserAccess -Settings (Get-GroupedAgentSettingsData)
                    }
                }

                if ($generation -ne $script:m365PortalConnectionGeneration) {
                    throw 'The portal connection changed while reading the grouped agent data. Run the command again.'
                }

                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
                }
                return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentSetting'
            }
            'EligibilityConfig' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agents/eligibilityconfig' -CacheKey 'M365AdminAgentSetting:EligibilityConfig' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ManagementPreferences' {
                $headers = @{ 'x-adminapp-request' = '/agents/map' }
                $result = Get-M365AdminPortalData -Path '/admin/api/agentmanagement/preferences' -CacheKey 'M365AdminAgentSetting:ManagementPreferences' -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'Templates' {
                return Resolve-M365AdminOutput -DefaultValue (Get-TemplatesPayload) -Raw:$Raw -RawJson:$RawJson
            }
            { $_ -in 'AllowedAgentTypes', 'Sharing', 'UserAccess' } {
                $settings = Get-AgentSettingsData
                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue $settings -Raw:$Raw -RawJson:$RawJson
                }
                return ConvertTo-AgentSettingView -ViewName $Name -Settings $settings
            }
        }
    }
}