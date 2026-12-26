function Get-M365PortalShellIdentity {
    <#
    .SYNOPSIS
        Reads identity evidence from the portal shell's nested JSON objects.

    .DESCRIPTION
        Returns the nested client data object when both JSON layers are valid.
        Missing or malformed data yields no identity.

    .PARAMETER Shell
        Parsed shell response containing the navigation data.

    .EXAMPLE
        Get-M365PortalShellIdentity -Shell $sampleShell
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        $Shell
    )

    try {
        if ($Shell.shellInfo.navBarJson -is [string]) {
            $navigation = ConvertFrom-Json -InputObject $Shell.shellInfo.navBarJson -NoEnumerate -Depth 30 -ErrorAction Stop
            if ($navigation.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject] -and
                $navigation.ClientData -is [string]) {
                $client = ConvertFrom-Json -InputObject $navigation.ClientData -NoEnumerate -Depth 30 -ErrorAction Stop
                if ($client.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
                    return $client
                }
            }
        }
    }
    catch {
        # Malformed evidence cannot corroborate the session.
        return $null
    }
}
