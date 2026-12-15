function Invoke-M365AdminSettingsReadback {
    <#
    .SYNOPSIS
        Runs settings readback under the identity that performed the write.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [hashtable]$ExpectedConnection,

        [Parameter(Mandatory)]
        [string[]]$RequestPath,

        [Parameter(Mandatory)]
        [scriptblock]$Readback,

        $WriteResult
    )

    $readbackContext = @{
        Generation = $ExpectedConnection.Generation
        TenantId   = $ExpectedConnection.TenantId
        WebSession = $script:m365PortalSession
        Skipped    = $false
    }

    if (Test-M365PortalConnectionGeneration @ExpectedConnection -RequestPath $RequestPath) {
        $previousContext = $script:m365SettingsReadbackContext
        $script:m365SettingsReadbackContext = $readbackContext
        try {
            $items = @(& $Readback)
        }
        catch {
            if (-not $readbackContext.Skipped) {
                throw
            }
        }
        finally {
            $script:m365SettingsReadbackContext = $previousContext
        }

        # A getter can handle an individual request failure. Discard all readback output if a guard blocked any request.
        if (-not $readbackContext.Skipped) {
            foreach ($item in $items) {
                $PSCmdlet.WriteObject($item, $false)
            }
            return
        }
    }

    if ($null -ne $WriteResult) {
        $PSCmdlet.WriteObject($WriteResult, $false)
    }
}
