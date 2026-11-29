function Get-M365AdminCopilotPromptAnalytics {
    <#
    .SYNOPSIS
        Retrieves usage analytics for published Copilot prompts.

    .DESCRIPTION
        Reads the Analytics view under Copilot > Prompts for a selected reporting window.

    .PARAMETER Days
        Number of days in the reporting window. Defaults to 28.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the portal response envelope.

    .PARAMETER RawJson
        Returns the portal response envelope as formatted JSON.

    .EXAMPLE
        Get-M365AdminCopilotPromptAnalytics -Days 14

        Retrieves published prompt analytics for the last 14 days.

    .OUTPUTS
        Object
        Returns the portal response envelope containing a value array.
    #>
    [CmdletBinding()]
    param (
        [ValidateSet(7, 14, 28)]
        [int]$Days = 28,

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $cvid = [guid]::NewGuid().ToString('D')
        $logicalId = [guid]::NewGuid().ToString('D')
        $path = "/fd/SubstrateSearchService/api/v1/tenant/promptanalytics?cvid=$cvid&logicalid=$logicalId"
        $body = @{ Window = $Days; Cvid = $cvid; LogicalId = $logicalId }
        $headers = @{ 'x-adminapp-request' = '/copilot/promptcatalog' }
        $result = Get-M365AdminPortalData -Path $path -Method Post -Body $body -Headers $headers -CacheKey "M365AdminCopilotPromptAnalytics:$Days" -Force:$Force
        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.CopilotPromptAnalytics'
    }
}
