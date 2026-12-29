function Get-M365AdminPlatformMetadataResult {
    <#
    .SYNOPSIS
        Retrieves home data or shell information for the admin center.

    .DESCRIPTION
        Caches the Homepage response and wraps it with platform metadata for default output.
        The calling getter supplies the endpoint and cache policy.

    .PARAMETER ItemName
        Name of the result and suffix of its M365Admin type name.

    .PARAMETER Label
        Display text used in verbose and failure messages.

    .PARAMETER Endpoint
        Portal-relative request path included in the default result.

    .PARAMETER CacheKey
        Key for the unmodified response.

    .PARAMETER Minutes
        Lifetime of a fresh cache entry in minutes.

    .PARAMETER Force
        Clears the selected entry before retrieval.

    .PARAMETER Raw
        Returns the provider payload.

    .PARAMETER RawJson
        Serializes the provider payload as formatted JSON.

    .EXAMPLE
        Get-M365AdminPlatformMetadataResult -ItemName ShellInfo -Label 'shell info' -Endpoint '/admin/api/coordinatedbootstrap/shellinfo' -CacheKey ShellInfo -Minutes 15

        Retrieves the shell information with a 15-minute cache lifetime.

    .OUTPUTS
        Object
        Returns a platform metadata result, the provider payload or formatted JSON.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$ItemName,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$Endpoint,
        [Parameter(Mandatory)][string]$CacheKey,
        [Parameter(Mandatory)][int]$Minutes,
        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    $metadata = @{
        TypeName = "M365Admin.$ItemName"
        Category = 'Platform metadata'
        ItemName = $ItemName
        Endpoint = $Endpoint
    }
    if ($Force) {
        Write-Verbose 'Force parameter specified, bypassing cache'
        Clear-M365Cache -CacheKey $CacheKey
    }
    else {
        $cached = Get-M365Cache -CacheKey $CacheKey -ErrorAction SilentlyContinue
        if ($cached -and $cached.NotValidAfter -gt (Get-Date)) {
            Write-Verbose "Using cached M365 admin $Label"
            $result = ConvertTo-M365AdminResult -InputObject $cached.Value @metadata
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue $cached.Value -Raw:$Raw -RawJson:$RawJson
        }
    }

    try {
        $payload = Invoke-M365PortalRequest -Path $Endpoint -Headers (Get-M365PortalContextHeaders -Context Homepage)
        if ($null -ne $payload) {
            Set-M365Cache -CacheKey $CacheKey -Value $payload -TTLMinutes $Minutes | Out-Null
        }
        $result = ConvertTo-M365AdminResult -InputObject $payload @metadata
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $payload -Raw:$Raw -RawJson:$RawJson
    }
    catch {
        throw "Failed to retrieve M365 admin ${Label}: $(Get-M365SafeFailureDetail -ErrorRecord $_)"
    }
}
