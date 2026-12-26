function Get-M365McpDomainPayload {
    <#
    .SYNOPSIS
        Reads the domain list for the MCP worker.

    .DESCRIPTION
        Returns the parsed JSON as a single value
        so the worker can distinguish an array from a single object.

    .EXAMPLE
        $readDomains = { Get-M365McpDomainPayload }
    #>
    # The worker validates its session on both sides of this read.
    $response = Invoke-M365PortalRequest -Path '/admin/api/Domains/List' -WebSession $script:m365PortalSession -SkipConnectionRefresh -SkipAutoHeal -RawResponse
    $payload = ConvertFrom-Json -InputObject $response.Content -NoEnumerate -Depth 20
    return ,$payload
}
