function Get-M365AdminAgent {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Agents area data.

    .DESCRIPTION
        Reads the Agents > All agents route family, including the Registry, Map Frontier,
        Requests, and Catalog views and their shared payloads. Use ShadowAgents to read
        the detected agent inventory from Agents > Shadow AI.

        Use LocalDefenderRuntimeProtectionAgents, LocalVsCodeAgents, or LocalAppControlAgents
        for one source from Agents > All agents > Local agents (Frontier). Each selector
        returns the portal object with its agents array in all output modes. These are
        opt-in inventory reads with no query parameters or pagination.

        Use RegistryInventory for the first page of the native All agents Registry.
        It requests up to 50 entries and preserves the portal response envelope with
        default, Raw, and RawJson output. The returned nextLink is metadata only.

        Use ExceptionsPreview for the bounded exceptions query observed during the
        Agents Overview load. It requests at most one matching agent and returns the
        portal response with aggregate count metadata. This selector has no pagination
        or full-list mode.

    .PARAMETER Name
        The Agents tab or payload group to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the underlying leaf payload bundle for the selected Agents view.

    .PARAMETER RawJson
        Returns the raw leaf payload bundle serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminAgent

        Retrieves the primary All agents payload set.

    .EXAMPLE
        Get-M365AdminAgent -Name ShadowAgents

        Lists the agents detected in the Shadow AI inventory.

    .EXAMPLE
        Get-M365AdminAgent -Name ExceptionsPreview -Force -RawJson

        Refreshes the bounded exceptions sample and returns the portal envelope as JSON.

    .EXAMPLE
        Get-M365AdminAgent -Name LocalVsCodeAgents -Force -RawJson

        Refreshes the Frontier VS Code inventory and returns the portal object as JSON.

    .EXAMPLE
        Get-M365AdminAgent -Name RegistryInventory -Force -RawJson

        Refreshes the first Registry inventory page and returns the portal envelope as JSON.

    .OUTPUTS
        Object
        Returns the selected Agents payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('AgentInsights', 'Agents', 'All', 'Catalog', 'DeletedAgents', 'ExceptionsPreview', 'LocalAppControlAgents', 'LocalDefenderRuntimeProtectionAgents', 'LocalVsCodeAgents', 'MapFrontier', 'Registry', 'RegistryInventory', 'RequestSettings', 'Requests', 'RiskyAgents', 'ShadowAgents', 'SharedSettings')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $sharedViewData = $null

        function Get-AgentViewLeaf {
            param ([string]$LeafName)

            if ($null -ne $sharedViewData -and $sharedViewData.ContainsKey($LeafName)) {
                return Copy-M365CacheValue -Value $sharedViewData[$LeafName]
            }

            $payload = Get-M365AdminAgent -Name $LeafName -Force:$Force
            if ($null -ne $sharedViewData -and $null -ne $payload) {
                $sharedViewData[$LeafName] = $payload
            }

            return $payload
        }

        function Get-AgentRawPayload {
            param (
                [Parameter(Mandatory)]
                [ValidateSet('All', 'Catalog', 'MapFrontier', 'Registry', 'Requests')]
                [string]$ViewName
            )

            switch ($ViewName) {
                'All' {
                    $result = [pscustomobject]@{
                        SharedSettings = Get-M365AdminAgent -Name SharedSettings -Force:$Force
                        RequestSettings = Get-M365AdminAgent -Name RequestSettings -Force:$Force
                        AgentInsights = Get-M365AdminAgent -Name AgentInsights -Force:$Force
                        RiskyAgents = Get-M365AdminAgent -Name RiskyAgents -Force:$Force
                        Agents = Get-M365AdminAgent -Name Agents -Force:$Force
                        CatalogItems = Get-M365AdminPortalData -Path '/fd/addins/api/actionableApps?workloads=MetaOS%2CSharedAgent&limit=200' -CacheKey 'M365AdminAgent:CatalogItems' -Force:$Force
                    }
                }
                'Registry' {
                    $result = [pscustomobject]@{
                        SharedSettings = Get-AgentViewLeaf -LeafName SharedSettings
                        AgentInsights = Get-AgentViewLeaf -LeafName AgentInsights
                        RiskyAgents = Get-AgentViewLeaf -LeafName RiskyAgents
                        Agents = Get-M365AdminAgent -Name Agents -Force:$Force
                    }
                }
                'MapFrontier' {
                    $result = [pscustomobject]@{
                        SharedSettings = Get-AgentViewLeaf -LeafName SharedSettings
                        AgentInsights = Get-AgentViewLeaf -LeafName AgentInsights
                        RiskyAgents = Get-AgentViewLeaf -LeafName RiskyAgents
                    }
                }
                'Requests' {
                    $result = [pscustomobject]@{
                        SharedSettings = Get-AgentViewLeaf -LeafName SharedSettings
                        RequestSettings = Get-M365AdminAgent -Name RequestSettings -Force:$Force
                        AgentInsights = Get-AgentViewLeaf -LeafName AgentInsights
                        RiskyAgents = Get-AgentViewLeaf -LeafName RiskyAgents
                    }
                }
                'Catalog' {
                    $result = [pscustomobject]@{
                        SharedSettings = Get-AgentViewLeaf -LeafName SharedSettings
                        AgentInsights = Get-AgentViewLeaf -LeafName AgentInsights
                        RiskyAgents = Get-AgentViewLeaf -LeafName RiskyAgents
                        CatalogItems = Get-M365AdminPortalData -Path '/fd/addins/api/actionableApps?workloads=MetaOS%2CSharedAgent&limit=200' -CacheKey 'M365AdminAgent:CatalogItems' -Force:$Force
                    }
                }
            }

            return Add-M365TypeName -InputObject $result -TypeName "M365Admin.Agent.$ViewName.Raw"
        }

        function Get-AgentView {
            param ([string]$ViewName)

            $rawResult = Get-AgentRawPayload -ViewName $ViewName
            if ($Raw -or $RawJson) {
                return Resolve-M365AdminOutput -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
            }

            $properties = [ordered]@{}
            foreach ($property in $rawResult.PSObject.Properties) {
                $propertyName = if ($property.Name -eq 'SharedSettings') { 'Settings' } else { $property.Name }
                $properties.Add($propertyName, $property.Value)
            }
            return Add-M365TypeName -InputObject ([pscustomobject]$properties) -TypeName "M365Admin.Agent.$ViewName"
        }

        $localSource = switch ($Name) {
            'LocalDefenderRuntimeProtectionAgents' { 'DefenderRuntimeProtection' }
            'LocalVsCodeAgents' { 'vsCode' }
            'LocalAppControlAgents' { 'appControl' }
        }
        if ($localSource) {
            $path = "/admin/api/agenticapps/shadowAgents/$localSource/agents"
            $result = Get-M365AdminPortalData -Path $path -CacheKey "M365AdminAgent:LocalAgents:$localSource" -Method Get -Force:$Force
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        switch ($Name) {
            'All' {
                $generation = $script:m365PortalConnectionGeneration
                if ($Raw -or $RawJson) {
                    $result = Get-AgentRawPayload -ViewName All
                }
                else {
                    $sharedViewData = @{}
                    $result = [pscustomobject]@{
                        Registry    = Get-AgentView -ViewName Registry
                        MapFrontier = Get-AgentView -ViewName MapFrontier
                        Requests    = Get-AgentView -ViewName Requests
                        Catalog     = Get-AgentView -ViewName Catalog
                    }
                }

                if ($generation -ne $script:m365PortalConnectionGeneration) {
                    throw 'The portal connection changed while reading the grouped agent data. Run the command again.'
                }

                if ($Raw -or $RawJson) {
                    return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
                }
                return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.Agent'
            }
            'SharedSettings' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/v2/settings?keys=IsTenantEligibleForEntireOrgEmail,AreFirstPartyAppsAllowed,AreThirdPartyAppsAllowed,AreLOBAppsAllowed,AreMicrosoftCertified3PAppsAllowed,MetaOSCopilotExtensibilitySettings' -CacheKey 'M365AdminAgent:SharedSettings' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'RequestSettings' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/v2/settings?keys=MetaOSCopilotExtensibilitySettings,AreFirstPartyAppsAllowed,AreThirdPartyAppsAllowed,AreLOBAppsAllowed,AdminRoles,AllowOrgWideSharing' -CacheKey 'M365AdminAgent:RequestSettings' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ShadowAgents' {
                $agents = Get-M365AdminPortalData -Path '/admin/api/agenticapps/getShadowAgents' -CacheKey 'M365AdminAgent:ShadowAgents' -Force:$Force -PreserveJsonArray
                if ($null -eq $agents) {
                    $agents = @()
                }

                return Resolve-M365AdminOutput -DefaultValue @($agents) -Raw:$Raw -RawJson:$RawJson
            }
            'AgentInsights' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/apps/insight?workload=SharedAgent&entraScopes=EntraAgentBlueprintSP,EntraAgentPVA,EntraAgentIdentity' -CacheKey 'M365AdminAgent:AgentInsights' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'RiskyAgents' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentusers/metrics/agents/risky?maxCount=0' -CacheKey 'M365AdminAgent:RiskyAgents' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ExceptionsPreview' {
                $path = '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=1&hasExceptions=true'
                $result = Get-M365AdminPortalData -Path $path -CacheKey 'M365AdminAgent:ExceptionsPreview' -Method Get -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'RegistryInventory' {
                $path = '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=50&sortBy=LastUpdatedDate&sortOrder=Desc&returnIfCacheIsNotReady=true'
                $result = Get-M365AdminPortalData -Path $path -CacheKey 'M365AdminAgent:RegistryInventory' -Method Get -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'DeletedAgents' {
                $path = '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=50&status=softdeleted&sortBy=LastUpdatedDate&sortOrder=Desc'
                $headers = @{ 'x-adminapp-request' = '/agents/deleted-agents' }
                $result = Get-M365AdminPortalData -Path $path -CacheKey 'M365AdminAgent:DeletedAgents' -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'Agents' {
                $result = Get-M365AdminPortalData -Path '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared&limit=200&creatorId=none' -CacheKey 'M365AdminAgent:Agents' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'Registry' { return Get-AgentView -ViewName Registry }
            'MapFrontier' { return Get-AgentView -ViewName MapFrontier }
            'Requests' { return Get-AgentView -ViewName Requests }
            'Catalog' { return Get-AgentView -ViewName Catalog }
        }
    }
}
