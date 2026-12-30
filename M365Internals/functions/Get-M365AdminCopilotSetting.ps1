function Get-M365AdminCopilotSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Copilot settings data.

    .DESCRIPTION
        By default, reads each of ten settings once and returns the Optimize and ViewAll
        pages. ViewAll contains independent copies of the first five settings from Optimize.
        Changing one page leaves the other unchanged. Selecting ViewAll alone reads only
        those five settings. Optimize also includes audit, AI baseline, Purview for AI,
        compliance recommendation and default DLP policy data. If an optional section is
        unavailable, its result can include the reason and a suggested action.

    .PARAMETER Name
        Selects All (the default), Optimize, ViewAll or an individual setting.
        Request PanelPreferences explicitly for the signed-in administrator's panel
        preferences or CodeAutoApprove for the Copilot Code automatic-approval policy.
        ComplianceRecommendation is part of Optimize and raw All and cannot be selected by name.

    .PARAMETER Force
        Bypasses the cache. With -Name All, retrieves each of the ten settings once
        and uses those values for both pages.

    .PARAMETER Raw
        For All, returns the ten Optimize settings in one flat object. For a named page
        or individual setting, returns the same payload as the default view of that selection.

    .PARAMETER RawJson
        Serializes the raw payload as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminCopilotSetting

        Returns an object with Optimize and ViewAll properties.

    .EXAMPLE
        Get-M365AdminCopilotSetting -Raw

        Returns all ten settings once in a single object.

    .EXAMPLE
        Get-M365AdminCopilotSetting -Name CodeAutoApprove

        Retrieves the Copilot Code automatic-approval policy payload.

    .OUTPUTS
        System.Object
        The selected page, settings bundle or individual payload.

        System.String
        The raw payload as formatted JSON when RawJson is specified.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('AIBaselineSummary', 'All', 'AuditEnabled', 'AzureSubscriptions', 'CodeAutoApprove', 'CopilotChatBillingPolicy', 'DefaultDlpPolicy', 'Dismissed', 'Optimize', 'PanelPreferences', 'PurviewForAISetting', 'Recommendations', 'SecurityCopilotAuth', 'ViewAll')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        if ($Name -eq 'PanelPreferences') {
            $result = Get-M365AdminPortalData -Path '/admin/api/copilot/getPreferences' -CacheKey 'M365AdminCopilotSetting:PanelPreferences' -Force:$Force
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        if ($Name -eq 'CodeAutoApprove') {
            $result = Get-M365AdminPortalData -Path '/admin/api/copilotsettings/CopilotCodeAutoApprove/settinginfo' -Method Get -CacheKey 'M365AdminCopilotSetting:CodeAutoApprove' -Force:$Force
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        function Get-CopilotResult {
            param (
                [Parameter(Mandatory)]
                [string]$ResultName,

                [Parameter(Mandatory)]
                [scriptblock]$ScriptBlock
            )

            try {
                & $ScriptBlock
            }
            catch {
                if ($_.FullyQualifiedErrorId -eq 'M365CacheReadConnectionChanged') { throw }
                New-M365AdminUnavailableResultFromError -Name $ResultName -Area 'Copilot settings section' -DefaultDescription 'The Copilot settings section did not return a usable payload.' -ErrorMessage $_.Exception.Message
            }
        }

        function Get-CopilotLeafPayload {
            param (
                [Parameter(Mandatory)]
                [ValidateSet('All', 'Optimize', 'ViewAll', 'Raw')]
                [string]$View
            )

            $payload = [ordered]@{
                Recommendations          = Get-M365AdminCopilotSetting -Name Recommendations -Force:$Force
                Dismissed                = Get-M365AdminCopilotSetting -Name Dismissed -Force:$Force
                SecurityCopilotAuth      = Get-M365AdminCopilotSetting -Name SecurityCopilotAuth -Force:$Force
                AzureSubscriptions       = Get-M365AdminCopilotSetting -Name AzureSubscriptions -Force:$Force
                CopilotChatBillingPolicy = Get-M365AdminCopilotSetting -Name CopilotChatBillingPolicy -Force:$Force
            }

            if ($View -eq 'All') {
                $viewAll = Copy-M365CacheValue -Value ([pscustomobject]$payload)
            }

            if ($View -ne 'ViewAll') {
                $payload.AuditEnabled = Get-CopilotResult -ResultName 'AuditEnabled' -ScriptBlock {
                    Get-M365AdminCopilotSetting -Name AuditEnabled -Force:$Force
                }
                $payload.AIBaselineSummary = Get-M365AdminCopilotSetting -Name AIBaselineSummary -Force:$Force
                $payload.PurviewForAISetting = Get-M365AdminCopilotSetting -Name PurviewForAISetting -Force:$Force
                $payload.ComplianceRecommendation = Get-CopilotResult -ResultName 'ComplianceRecommendation' -ScriptBlock {
                    Get-M365AdminPortalData -Path "/fd/purview/apiproxy/di/find/PurviewForAI?tenantId=$tenantId&filter=$purviewFilter14&startTime=$startTime&endTime=$endTime" -CacheKey 'M365AdminCopilotSetting:ComplianceRecommendation' -Force:$Force
                }
                $payload.DefaultDlpPolicy = Get-M365AdminCopilotSetting -Name DefaultDlpPolicy -Force:$Force
            }

            if ($View -eq 'All') {
                $result = [pscustomobject]@{
                    Optimize = Add-M365TypeName -InputObject ([pscustomobject]$payload) -TypeName 'M365Admin.CopilotSetting.Optimize'
                    ViewAll  = Add-M365TypeName -InputObject $viewAll -TypeName 'M365Admin.CopilotSetting.ViewAll'
                }
                return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.CopilotSetting'
            }

            return Add-M365TypeName -InputObject ([pscustomobject]$payload) -TypeName "M365Admin.CopilotSetting.$View"
        }

        function Get-PurviewAIBaselineSummary {
            param (
                [Parameter(Mandatory)]
                [string]$CacheKey,

                [Parameter(Mandatory)]
                [switch]$BypassCache
            )

            $purviewHeaders = @{
                tenantid = $tenantId
                'x-tid' = $tenantId
                'client-type' = 'purview'
                'x-clientpage' = '/'
                'client-version' = '1.0.2774.1'
                'x-tabvisible' = 'visible'
                'x-clientpkgversion' = ''
                'client-request-id' = [guid]::NewGuid().ToString()
            }

            Get-M365AdminPortalData -Path '/fd/purview/apiproxy/cpm/v1.0/Tenant/AIBaselineSummary' -CacheKey $CacheKey -Headers $purviewHeaders -Force:$BypassCache
        }

        $tenantId = Get-M365PortalTenantId
        $windowEnd = (Get-Date).ToUniversalTime()
        $windowStart = $windowEnd.AddDays(-31)
        $policyFilter = [uri]::EscapeDataString("Identity eq 'Default DLP policy - Protect sensitive M365 Copilot interactions'")
        $purviewFilter14 = [uri]::EscapeDataString("PurviewAIScenario eq 'P4AIAdhocQuery14' and HostNames eq '' and SensitiveInfoTypes eq 'None'")
        $startTime = [uri]::EscapeDataString($windowStart.ToString('o'))
        $endTime = [uri]::EscapeDataString($windowEnd.ToString('o'))

        switch ($Name) {
            'All' {
                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue (Get-CopilotLeafPayload -View Raw) -Raw:$Raw -RawJson:$RawJson
                }

                return Get-CopilotLeafPayload -View All
            }
            'Recommendations' {
                return Resolve-M365AdminOutput -DefaultValue (Get-M365AdminPortalData -Path '/admin/api/recommendations/m365/ccs' -CacheKey 'M365AdminCopilotSetting:Recommendations' -Force:$Force) -Raw:$Raw -RawJson:$RawJson
            }
            'Dismissed' {
                return Resolve-M365AdminOutput -DefaultValue (Get-M365AdminPortalData -Path '/admin/api/copilotsettings/settings/dismissed' -CacheKey 'M365AdminCopilotSetting:Dismissed' -Force:$Force) -Raw:$Raw -RawJson:$RawJson
            }
            'SecurityCopilotAuth' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotResult -ResultName 'SecurityCopilotAuth' -ScriptBlock { Get-M365AdminPortalData -Path '/admin/api/copilotsettings/securitycopilot/auth' -CacheKey 'M365AdminCopilotSetting:SecurityCopilotAuth' -Force:$Force }) -Raw:$Raw -RawJson:$RawJson
            }
            'AzureSubscriptions' {
                return Resolve-M365AdminOutput -DefaultValue (Get-M365AdminPortalData -Path '/admin/api/syntexbilling/azureSubscriptions' -CacheKey 'M365AdminCopilotSetting:AzureSubscriptions' -Force:$Force) -Raw:$Raw -RawJson:$RawJson
            }
            'CopilotChatBillingPolicy' {
                return Resolve-M365AdminOutput -DefaultValue (Get-M365AdminPortalData -Path '/_api/v2.1/billingPolicies?feature=M365CopilotChat' -CacheKey 'M365AdminCopilotSetting:CopilotChatBillingPolicy' -Force:$Force) -Raw:$Raw -RawJson:$RawJson
            }
            'AuditEnabled' {
                return Resolve-M365AdminOutput -DefaultValue (Get-M365AdminPortalData -Path '/fd/purview/apiproxy/adtsch/AuditEnabled' -CacheKey 'M365AdminCopilotSetting:AuditEnabled' -Force:$Force) -Raw:$Raw -RawJson:$RawJson
            }
            'AIBaselineSummary' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotResult -ResultName 'AIBaselineSummary' -ScriptBlock { Get-PurviewAIBaselineSummary -CacheKey 'M365AdminCopilotSetting:AIBaselineSummary' -BypassCache:$Force }) -Raw:$Raw -RawJson:$RawJson
            }
            'PurviewForAISetting' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotResult -ResultName 'PurviewForAISetting' -ScriptBlock { Get-M365AdminPortalData -Path "/fd/purview/apiproxy/di/find/PurviewForAISetting?tenantId=$tenantId" -CacheKey 'M365AdminCopilotSetting:PurviewForAISetting' -Force:$Force }) -Raw:$Raw -RawJson:$RawJson
            }
            'DefaultDlpPolicy' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotResult -ResultName 'DefaultDlpPolicy' -ScriptBlock { Get-M365AdminPortalData -Path "/fd/purview/apiproxy/di/find/DlpCompliancePolicy?tenantId=$tenantId&filter=$policyFilter" -CacheKey 'M365AdminCopilotSetting:DefaultDlpPolicy' -Force:$Force }) -Raw:$Raw -RawJson:$RawJson
            }
            'Optimize' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotLeafPayload -View Optimize) -Raw:$Raw -RawJson:$RawJson
            }
            'ViewAll' {
                return Resolve-M365AdminOutput -DefaultValue (Get-CopilotLeafPayload -View ViewAll) -Raw:$Raw -RawJson:$RawJson
            }
        }
    }
}
