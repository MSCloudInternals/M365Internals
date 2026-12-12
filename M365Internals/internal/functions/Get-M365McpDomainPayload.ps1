function Get-M365McpDomainPayload {
    # The worker validates its session on both sides of this read.
    $response = Invoke-M365PortalRequest -Path '/admin/api/Domains/List' -WebSession $script:m365PortalSession -SkipConnectionRefresh -SkipAutoHeal -RawResponse
    $payload = ConvertFrom-Json -InputObject $response.Content -NoEnumerate -Depth 20
    return ,$payload
}
