function Get-M365AdminHealth {
    <#
    .SYNOPSIS
        Retrieves a Message Center or Service Health view from the Microsoft 365 admin center.

    .DESCRIPTION
        Reads one view and preserves the complete response envelope. MessageCenterMessages
        and ServiceHealthActiveCM support optional OData filtering and paging. Each call
        retrieves a single page and sends only the query options you supply.

        The portal can return HTTP 404 for MessageCenterPlannerIntegrationPreferences
        when Planner integration has not been configured.

    .PARAMETER Name
        Selects MessageCenterMessages, MessageCenterDisplayPreferences,
        MessageCenterPlannerIntegrationPreferences, MessageCenterPlannerIntegrationTaskSet,
        MessageCenterConfiguration, ServiceHealthDisplayPreferences or ServiceHealthActiveCM.

    .PARAMETER Filter
        OData filter expression for MessageCenterMessages or ServiceHealthActiveCM.
        Supply the unencoded expression without the $filter prefix.

    .PARAMETER Top
        Maximum number of results to request for MessageCenterMessages or ServiceHealthActiveCM.

    .PARAMETER Skip
        Number of results to skip for MessageCenterMessages or ServiceHealthActiveCM.

    .PARAMETER Force
        Bypasses the cached response for the selected view and query.

    .PARAMETER Raw
        Returns the original response envelope without the view-specific PowerShell type name.

    .PARAMETER RawJson
        Returns the response envelope as formatted JSON. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminHealth -Name MessageCenterMessages -Top 25 -Skip 25

        Requests up to 25 messages after the first 25.

    .EXAMPLE
        Get-M365AdminHealth -Name ServiceHealthActiveCM -Force -RawJson

        Retrieves fresh active change management status as JSON.

    .EXAMPLE
        Get-M365AdminHealth -Name MessageCenterDisplayPreferences -Raw

        Returns the original Message Center display preferences.

    .INPUTS
        None. This command does not accept pipeline input.

    .OUTPUTS
        System.Object
        The response envelope with a view-specific type name by default. A top-level
        array remains a single array, even when empty or containing only one item.

        System.String
        Formatted JSON when RawJson is specified.
    #>
    [CmdletBinding(DefaultParameterSetName = 'View')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'View')]
        [Parameter(Mandatory, ParameterSetName = 'Query')]
        [ValidateSet(
            'MessageCenterMessages',
            'MessageCenterDisplayPreferences',
            'MessageCenterPlannerIntegrationPreferences',
            'MessageCenterPlannerIntegrationTaskSet',
            'MessageCenterConfiguration',
            'ServiceHealthDisplayPreferences',
            'ServiceHealthActiveCM'
        )]
        [string]$Name,

        [Parameter(ParameterSetName = 'Query')]
        [ValidateNotNullOrWhiteSpace()]
        [string]$Filter,

        [Parameter(ParameterSetName = 'Query')]
        [ValidateRange('NonNegative')]
        [int]$Top,

        [Parameter(ParameterSetName = 'Query')]
        [ValidateRange('NonNegative')]
        [int]$Skip,

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $views = @{
            MessageCenterMessages                      = '/admin/api/messagecenter'
            MessageCenterDisplayPreferences            = '/admin/api/messagecenter/GetDisplayPreferences'
            MessageCenterPlannerIntegrationPreferences = '/admin/api/messagecenter/GetPlannerIntegrationPreferences'
            MessageCenterPlannerIntegrationTaskSet     = '/admin/api/messagecenter/GetPlannerIntegrationTaskSet'
            MessageCenterConfiguration                 = '/admin/api/messagecenter/configuration'
            ServiceHealthDisplayPreferences            = '/admin/api/servicehealth/getDisplayPreferences'
            ServiceHealthActiveCM                      = '/admin/api/servicehealth/status/activeCM'
        }
        $view = ($views.Keys -eq $Name)[0]
        $path = $views[$view]
        $cacheKey = "M365AdminHealth:$view"

        if ($PSCmdlet.ParameterSetName -eq 'Query') {
            if ($view -notin 'MessageCenterMessages', 'ServiceHealthActiveCM') {
                throw 'Filter, Top and Skip are supported only for MessageCenterMessages and ServiceHealthActiveCM.'
            }

            $query = @(
                if ($PSBoundParameters.ContainsKey('Filter')) {
                    '$filter={0}' -f [uri]::EscapeDataString($Filter)
                }
                if ($PSBoundParameters.ContainsKey('Top')) {
                    '$top={0}' -f $Top.ToString([cultureinfo]::InvariantCulture)
                }
                if ($PSBoundParameters.ContainsKey('Skip')) {
                    '$skip={0}' -f $Skip.ToString([cultureinfo]::InvariantCulture)
                }
            )
            $path += '?' + ($query -join '&')
            # Preserve case-sensitive filter values in the case-insensitive cache.
            $pathBytes = [Text.Encoding]::UTF8.GetBytes($path)
            $cacheKey += ':' + [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($pathBytes))
        }

        $result = Get-M365AdminPortalData -Path $path -Method Get -CacheKey $cacheKey -Force:$Force -PreserveJsonArray
        if ($null -eq $result -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        if (-not $Raw) {
            $result = $result.PSObject.Copy()
            $null = Add-M365TypeName -InputObject $result -TypeName "M365Admin.Health.$view"
        }
        $PSCmdlet.WriteObject($result, $false)
    }
}
