function Get-M365AdminAgentTool {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Agents tools data.

    .DESCRIPTION
        Reads the Agents > Tools payloads. For compatibility, the default All view returns
        only the MCP server inventory in a McpServers property. Select other views explicitly.
        Select Registry to read the Plugins registry one page at a time, or RegistryCounts for the registry count payload.
        Select PendingRequests to read pending tool requests one page at a time. Use PendingRequestCount
        or ConnectorCount to read the corresponding Tools counter.
        Select PowerPlatformConnectorCount for the Power Platform-filtered connector count.

    .PARAMETER Name
        All (the default) wraps only McpServers, including with Raw or RawJson.
        Named views return the selected payload directly. Registry returns up to 500 plugin tools
        per page and preserves the portal response, including its nextLink when present. PendingRequests
        returns up to 500 pending requests and preserves the nextPageToken when present.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw Agents tools payload for the selected view.

    .PARAMETER RawJson
        Returns the raw Agents tools payload serialized as formatted JSON.

    .PARAMETER ContinuationToken
        An opaque nextLink from the previous Registry response or nextPageToken from the previous
        PendingRequests response. Omit it for the first page. Tokens cannot contain control characters.
        PendingRequests continuation in the POST body is inferred from the native first page
        and verified with mocks only.

    .EXAMPLE
        Get-M365AdminAgentTool

        Retrieves only the MCP server inventory under McpServers, equivalent to -Name All.

    .EXAMPLE
        Get-M365AdminAgentTool -Name Registry

        Retrieves the first page of plugins in the Agent Tools registry.

    .EXAMPLE
        Get-M365AdminAgentTool -Name PowerPlatformConnectorCount

        Returns the Power Platform-filtered connector response with numeric count and boolean powerPlatformUnavailable.

    .EXAMPLE
        $firstPage = Get-M365AdminAgentTool -Name Registry
        if ($firstPage.nextLink) {
            $nextPage = Get-M365AdminAgentTool -Name Registry -ContinuationToken $firstPage.nextLink
        }

        Retrieves the next Plugins registry page when the previous page provides a cursor.

    .OUTPUTS
        Object
        Returns the selected Agents tools payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('All', 'ConnectorCount', 'McpServers', 'PendingRequestCount', 'PendingRequests', 'PowerPlatformConnectorCount', 'Registry', 'RegistryCounts')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson,

        [Parameter()]
        [ValidateNotNullOrWhiteSpace()]
        [string]$ContinuationToken
    )

    begin {
        $pageSuffix = ''
        if ($PSBoundParameters.ContainsKey('ContinuationToken')) {
            if ($Name -notin @('Registry', 'PendingRequests')) {
                throw 'ContinuationToken is supported only for the Registry and PendingRequests views.'
            }

            if ($ContinuationToken -match '\p{Cc}') {
                throw 'ContinuationToken cannot contain control characters.'
            }

            $tokenBytes = [Text.Encoding]::UTF8.GetBytes($ContinuationToken)
            $tokenHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($tokenBytes))
            $pageSuffix = ':Page:' + $tokenHash
        }
    }

    process {
        switch ($Name) {
            'All' {
                $rawResult = [pscustomobject]@{
                    McpServers = Get-M365AdminAgentTool -Name McpServers -Force:$Force
                }

                if ($Raw -or $RawJson) {
                    $rawResult = Add-M365TypeName -InputObject $rawResult -TypeName 'M365Admin.AgentTool.Raw'
                    return Resolve-M365AdminOutput -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
                }

                $result = [pscustomobject]@{
                    McpServers = $rawResult.McpServers
                }

                return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.AgentTool'
            }
            'Registry' {
                $headers = @{ 'x-adminapp-request' = '/agents/tools/all/plugins' }
                $path = '/admin/api/agentssettings/agenttools/rows?type=Plugin&pageSize=500'
                $cacheKey = 'M365AdminAgentTool:Registry' + $pageSuffix
                if ($pageSuffix) {
                    $path += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken)
                }

                $result = Get-M365AdminPortalData -Path $path -CacheKey $cacheKey -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'RegistryCounts' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/agenttools/counts' -CacheKey 'M365AdminAgentTool:RegistryCounts' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'PendingRequests' {
                $headers = @{ 'x-adminapp-request' = '/agents/tools/requests' }
                $body = @{ pageSize = 500; searchText = ''; nextPageToken = $null }
                if ($pageSuffix) {
                    $body.nextPageToken = $ContinuationToken
                }

                $cacheKey = 'M365AdminAgentTool:PendingRequests' + $pageSuffix
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/titles/requests/pending/list' -Method Post -Body $body -CacheKey $cacheKey -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'PendingRequestCount' {
                $headers = @{ 'x-adminapp-request' = '/agents/tools/all/plugins' }
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/titles/requests/pending/count' -CacheKey 'M365AdminAgentTool:PendingRequestCount' -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'ConnectorCount' {
                $headers = @{ 'x-adminapp-request' = '/agents/tools/all/plugins' }
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/connectors/count' -CacheKey 'M365AdminAgentTool:ConnectorCount' -Headers $headers -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'PowerPlatformConnectorCount' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/connectors/count?powerPlatformOnly=true' -CacheKey 'M365AdminAgentTool:PowerPlatformConnectorCount' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'McpServers' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/mcpservers' -CacheKey 'M365AdminAgentTool:McpServers' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
        }
    }
}
