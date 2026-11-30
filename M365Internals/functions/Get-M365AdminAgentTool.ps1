function Get-M365AdminAgentTool {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Agents tools data.

    .DESCRIPTION
        Reads the Agents > Tools payloads. The default returns the MCP server inventory.
        Select Registry to read the Plugins registry one page at a time, or RegistryCounts for the registry count payload.
        Select PendingRequests for the first page of pending tool requests. Use PendingRequestCount
        or ConnectorCount to read the corresponding Tools counter.

    .PARAMETER Name
        The tools payload to retrieve. Registry returns up to 500 plugin tools per page
        and preserves the portal response, including its nextLink when present. PendingRequests
        returns up to 500 pending requests and preserves the nextPageToken when present.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw Agents tools payload for the selected view.

    .PARAMETER RawJson
        Returns the raw Agents tools payload serialized as formatted JSON.

    .PARAMETER ContinuationToken
        The opaque nextLink value from the previous Registry response. Omit it for the first page.

    .EXAMPLE
        Get-M365AdminAgentTool

        Retrieves the Agents tools payloads.

    .EXAMPLE
        Get-M365AdminAgentTool -Name Registry

        Retrieves the first page of plugins in the Agent Tools registry.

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
        [ValidateSet('All', 'ConnectorCount', 'McpServers', 'PendingRequestCount', 'PendingRequests', 'Registry', 'RegistryCounts')]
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
        if ($PSBoundParameters.ContainsKey('ContinuationToken') -and $Name -ne 'Registry') {
            throw 'ContinuationToken is supported only for the Registry view.'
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
                $cacheKey = 'M365AdminAgentTool:Registry'
                if ($PSBoundParameters.ContainsKey('ContinuationToken')) {
                    $path += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken)
                    $tokenBytes = [Text.Encoding]::UTF8.GetBytes($ContinuationToken)
                    $tokenHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($tokenBytes))
                    $cacheKey += ':Page:' + $tokenHash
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
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/titles/requests/pending/list' -Method Post -Body $body -CacheKey 'M365AdminAgentTool:PendingRequests' -Headers $headers -Force:$Force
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
            'McpServers' {
                $result = Get-M365AdminPortalData -Path '/admin/api/agentssettings/mcpservers' -CacheKey 'M365AdminAgentTool:McpServers' -Force:$Force
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
        }
    }
}