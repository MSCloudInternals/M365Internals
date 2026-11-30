function Get-M365AdminAgentOverview {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Agents overview data.

    .DESCRIPTION
        Reads the Agents > Overview payloads used for agent inventory, adoption, top-agent,
        risky-agent, and eligibility views.

    .PARAMETER Name
        The overview payload group to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the underlying leaf payload bundle for the selected overview view.

    .PARAMETER RawJson
        Returns the raw overview payload bundle serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminAgentOverview

        Retrieves the primary Agents overview payload set.

    .OUTPUTS
        Object
        Returns the selected Agents overview payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('ActionableApps', 'AgentInsights', 'Agents', 'All', 'FrontierAccess', 'OfferRecommendations', 'Products', 'RiskyAgents', 'Summary', 'TopAgentsByDailyActiveUsers', 'UsageDailyMetrics', 'UsageMetrics', 'UsageWoWMetrics')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        function Get-AgentOverviewRawPayload {
            param (
                [Parameter(Mandatory)]
                [ValidateSet('All', 'Summary')]
                [string]$ViewName
            )

            switch ($ViewName) {
                'Summary' {
                    $result = [pscustomobject]@{
                        AgentInsights = Get-M365AdminAgentOverview -Name AgentInsights -Force:$Force
                        RiskyAgents = Get-M365AdminAgentOverview -Name RiskyAgents -Force:$Force
                    }
                }
                'All' {
                    $result = [pscustomobject]@{
                        Products = Get-M365AdminAgentOverview -Name Products -Force:$Force
                        OfferRecommendations = Get-M365AdminAgentOverview -Name OfferRecommendations -Force:$Force
                        UsageMetrics = Get-M365AdminAgentOverview -Name UsageMetrics -Force:$Force
                        UsageWoWMetrics = Get-M365AdminAgentOverview -Name UsageWoWMetrics -Force:$Force
                        UsageDailyMetrics = Get-M365AdminAgentOverview -Name UsageDailyMetrics -Force:$Force
                        TopAgentsByDailyActiveUsers = Get-M365AdminAgentOverview -Name TopAgentsByDailyActiveUsers -Force:$Force
                        Agents = Get-M365AdminAgentOverview -Name Agents -Force:$Force
                        ActionableApps = Get-M365AdminAgentOverview -Name ActionableApps -Force:$Force
                        AgentInsights = Get-M365AdminAgentOverview -Name AgentInsights -Force:$Force
                        FrontierAccess = Get-M365AdminAgentOverview -Name FrontierAccess -Force:$Force
                        RiskyAgents = Get-M365AdminAgentOverview -Name RiskyAgents -Force:$Force
                    }
                }
            }

            return Add-M365TypeName -InputObject $result -TypeName "M365Admin.AgentOverview.$ViewName.Raw"
        }

        function Get-AgentSummary {
            param (
                [Parameter(Mandatory)]
                [pscustomobject]$Payload
            )

            $riskyAgents = $Payload.RiskyAgents
            $counts = $Payload.AgentInsights.data.titlesInsight.Counts
            $metrics = $counts.AgentAggregatedMetricsResponse

            $result = [pscustomobject]@{
                TotalAgents = $metrics.summary.totalAgents
                TotalAgentsLastWeek = $metrics.summary.totalAgentsLastWeek
                BlockedAgents = $metrics.summary.blockedAgents
                TotalRiskyAgentCount = if ([string]::IsNullOrWhiteSpace([string]$riskyAgents.totalRiskyAgentCount)) { $metrics.summary.totalRiskyAgentCount } else { $riskyAgents.totalRiskyAgentCount }
                OrphanedAgents = $counts.OrphanedAgents
                CountsByAppType = @($metrics.countsByAppType)
                CountsByBuilder = @($metrics.countsByBuilder)
                RiskyAgentsDetails = @($riskyAgents.riskyAgentsDetails)
            }

            return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentOverview.Summary'
        }

        switch ($Name) {
            'All' {
                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue (Get-AgentOverviewRawPayload -ViewName All) -Raw:$Raw -RawJson:$RawJson
                }

                $summaryPayload = Get-AgentOverviewRawPayload -ViewName Summary
                $result = [pscustomobject]@{
                    Summary = Get-AgentSummary -Payload $summaryPayload
                    Products = Get-M365AdminAgentOverview -Name Products -Force:$Force
                    OfferRecommendations = Get-M365AdminAgentOverview -Name OfferRecommendations -Force:$Force
                    UsageMetrics = Get-M365AdminAgentOverview -Name UsageMetrics -Force:$Force
                    UsageWoWMetrics = Get-M365AdminAgentOverview -Name UsageWoWMetrics -Force:$Force
                    UsageDailyMetrics = Get-M365AdminAgentOverview -Name UsageDailyMetrics -Force:$Force
                    TopAgentsByDailyActiveUsers = Get-M365AdminAgentOverview -Name TopAgentsByDailyActiveUsers -Force:$Force
                    Agents = Get-M365AdminAgentOverview -Name Agents -Force:$Force
                    ActionableApps = Get-M365AdminAgentOverview -Name ActionableApps -Force:$Force
                    AgentInsights = $summaryPayload.AgentInsights
                    FrontierAccess = Get-M365AdminAgentOverview -Name FrontierAccess -Force:$Force
                    RiskyAgents = $summaryPayload.RiskyAgents
                }

                return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentOverview'
            }
            'Products' {
                $result = Get-M365AdminPortalData -Path '/admin/api/users/products' -CacheKey 'M365AdminAgentOverview:Products' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'Summary' {
                $payload = Get-AgentOverviewRawPayload -ViewName Summary
                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue $payload -Raw:$Raw -RawJson:$RawJson
                }

                return Get-AgentSummary -Payload $payload
            }
            'OfferRecommendations' {
                $result = [pscustomobject]@{
                    Offer48 = Get-M365AdminPortalData -Path '/admin/api/offerrec/offer/48' -CacheKey 'M365AdminAgentOverview:Offer48' -Force:$Force
                    Offer49 = Get-M365AdminPortalData -Path '/admin/api/offerrec/offer/49' -CacheKey 'M365AdminAgentOverview:Offer49' -Force:$Force
                }

                $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentOverview.OfferRecommendations'
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'UsageMetrics' {
                $result = Get-M365AdminPortalData -Path '/admin/api/reports/GetReportData?entityname=getCopilotAgentActiveUserRL30Metrics&pagesize=100' -CacheKey 'M365AdminAgentOverview:UsageMetrics' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'UsageWoWMetrics' {
                $result = Get-M365AdminPortalData -Path '/admin/api/reports/GetReportData?entityname=getCopilotAgentActiveUserRL30WoWMetrics&pagesize=100' -CacheKey 'M365AdminAgentOverview:UsageWoWMetrics' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'UsageDailyMetrics' {
                $result = Get-M365AdminPortalData -Path '/admin/api/reports/GetReportData?entityname=getCopilotAgentActiveUserRL30DailyMetrics&pagesize=100' -CacheKey 'M365AdminAgentOverview:UsageDailyMetrics' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'TopAgentsByDailyActiveUsers' {
                $result = Get-M365AdminPortalData -Path '/admin/api/reports/GetReportData?entityname=getCopilotTenantTopAgentsByDAU&pagesize=100' -CacheKey 'M365AdminAgentOverview:TopAgentsByDailyActiveUsers' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'Agents' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared&limit=200&creatorId=none' -CacheKey 'M365AdminAgentOverview:Agents' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ActionableApps' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/actionableApps?workloads=MetaOS%2CSharedAgent&limit=200' -CacheKey 'M365AdminAgentOverview:ActionableApps' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'AgentInsights' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/apps/insight?workload=SharedAgent&entraScopes=EntraAgentBlueprintSP,EntraAgentPVA,EntraAgentIdentity' -CacheKey 'M365AdminAgentOverview:AgentInsights' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'FrontierAccess' {
                $result = Get-M365AdminPortalData -Path '/admin/api/settings/company/frontier/access' -CacheKey 'M365AdminAgentOverview:FrontierAccess' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'RiskyAgents' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentusers/metrics/agents/risky?maxCount=3' -CacheKey 'M365AdminAgentOverview:RiskyAgents' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
        }
    }
}