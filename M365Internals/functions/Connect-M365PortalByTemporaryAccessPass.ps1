function Connect-M365PortalByTemporaryAccessPass {
    <#
    .SYNOPSIS
        Compatibility wrapper for Connect-M365Portal -TAP.

    .DESCRIPTION
        This is a convenience wrapper around Connect-M365Portal for the Temporary Access
        Pass sign-in flow. The cmdlet prompts for any missing interactive input and then
        lets the core portal connection path complete the admin bootstrap.

    .PARAMETER Username
        The username to use for Temporary Access Pass sign-in.

    .PARAMETER TemporaryAccessPass
        The Temporary Access Pass as a SecureString. Alias: TAP.

    .PARAMETER TenantId
        Optional tenant ID to use for tenant-scoped Temporary Access Pass sign-in.

    .PARAMETER UserAgent
        User-Agent string used during the Entra bootstrap and admin portal exchange.

    .PARAMETER SkipValidation
        Skips the admin portal validation probes after the session is established.

    .EXAMPLE
        $tap = Read-Host 'Temporary Access Pass' -AsSecureString
        Connect-M365PortalByTemporaryAccessPass -Username 'admin@contoso.com' -TAP $tap

        Connects to the Microsoft 365 admin portal by using the supplied Temporary Access Pass.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param (
        [string]$Username,

        [Alias('TAP')]
        [SecureString]$TemporaryAccessPass,

        [string]$TenantId,

        [string]$UserAgent = (Get-M365DefaultUserAgent),

        [switch]$SkipValidation
    )

    process {
        if (-not $TemporaryAccessPass) {
            if (-not $Username) {
                $Username = Read-Host 'Username'
                if (-not $Username) { throw 'No username provided.' }
                $PSBoundParameters.Username = $Username
            }
            $pass = Read-Host -AsSecureString "Temporary Access Pass for $Username"
            if (-not $pass) { throw 'No Temporary Access Pass provided.' }
            $PSBoundParameters.TemporaryAccessPass = $pass
        }
        Connect-M365Portal @PSBoundParameters
    }
}
