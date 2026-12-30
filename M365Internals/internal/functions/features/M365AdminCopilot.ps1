function Get-M365AdminCopilotBaselineHeader {
    <#
    .SYNOPSIS
        Builds the Purview headers for a Copilot AI baseline read.

    .DESCRIPTION
        Uses the tenant captured by the calling Copilot command and generates a fresh client request ID.

    .PARAMETER TenantId
        The portal tenant ID captured by the calling command.

    .EXAMPLE
        Get-M365AdminCopilotBaselineHeader -TenantId '11111111-1111-1111-1111-111111111111'

        Builds the baseline request headers for the specified tenant.

    .OUTPUTS
        System.Collections.Hashtable
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param (
        [Parameter(Mandatory)]
        [string]$TenantId
    )

    @{
        tenantid = $TenantId
        'x-tid' = $TenantId
        'client-type' = 'purview'
        'x-clientpage' = '/'
        'client-version' = '1.0.2774.1'
        'x-tabvisible' = 'visible'
        'x-clientpkgversion' = ''
        'client-request-id' = [guid]::NewGuid().ToString()
    }
}
