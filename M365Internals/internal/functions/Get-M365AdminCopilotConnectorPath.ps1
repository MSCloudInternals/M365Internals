function Get-M365AdminCopilotConnectorPath {
    <#
    .SYNOPSIS
        Resolves Copilot connector readback endpoint paths.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Connections', 'GallerySettings')]
        [string]$Name
    )

    switch ($Name) {
        'Connections' { '/fd/mssearchconnectors/v1.0/admin/connections/v2?filterActive=false&useCachedRead=true&includeFederatedConnections=true' }
        'GallerySettings' { "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings(Path='',LogicalId='all')" }
    }
}
