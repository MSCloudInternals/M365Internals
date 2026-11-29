function Get-M365AdminCopilotPrompt {
    <#
    .SYNOPSIS
        Retrieves the organization's published Copilot prompts.

    .DESCRIPTION
        Reads the published prompt collection from Copilot > Prompts in the Microsoft 365
        admin center.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the portal response envelope.

    .PARAMETER RawJson
        Returns the portal response envelope as formatted JSON.

    .EXAMPLE
        Get-M365AdminCopilotPrompt

        Retrieves the organization's published Copilot prompts.

    .OUTPUTS
        Object
        Returns the response envelope with its Prompts array.
    #>
    [CmdletBinding()]
    param (
        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $result = Get-M365AdminPortalData -Path '/fd/SubstrateSearchService/api/v1/tenant/adminprompts' -CacheKey 'M365AdminCopilotPrompt:Published' -Force:$Force
        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.CopilotPrompt'
    }
}
