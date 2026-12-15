function Connect-M365PortalByCredential {
    <#
    .SYNOPSIS
        Compatibility wrapper for Connect-M365Portal -Credential.

    .DESCRIPTION
        This is a convenience wrapper around Connect-M365Portal for the Entra credential-based
        sign-in flow. It supports PSCredential input, explicit username/password input, and
        interactive prompting when credentials are not supplied ahead of time.

        Optional MFA handling can be guided with -MfaMethod and automatically completed for
        Authenticator app OTP challenges when -TotpSecret is provided.

    .PARAMETER Credential
        A PSCredential object containing the username and password to submit.

    .PARAMETER Username
        The username to use for sign-in when not passing -Credential.

    .PARAMETER Password
        The password to use for sign-in when not passing -Credential.

    .PARAMETER TotpSecret
        Optional Base32-encoded TOTP secret used to automatically complete Authenticator
        app OTP challenges.

    .PARAMETER MfaMethod
        Preferred MFA method. Supported values are PhoneAppOTP, PhoneAppNotification,
        and OneWaySMS.

    .PARAMETER TenantId
        Optional tenant ID to keep the final admin portal session aligned to a specific tenant.

    .PARAMETER TimeoutSeconds
        Maximum time to wait for credential MFA to complete.

    .PARAMETER UserAgent
        User-Agent string used during the Entra bootstrap and admin portal exchange.

    .PARAMETER SkipValidation
        Skips the admin portal validation probes after the session is established.

    .EXAMPLE
        Connect-M365PortalByCredential

        Prompts for credentials and connects to the Microsoft 365 admin portal.

    .EXAMPLE
        Connect-M365PortalByCredential -Credential (Get-Credential) -TotpSecret $totpSecret

        Connects by using the programmatic Entra credential flow with automatic TOTP handling.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    [CmdletBinding(DefaultParameterSetName = 'Credential')]
    [OutputType([pscustomobject])]
    param (
        [Parameter(ParameterSetName = 'Credential')]
        [PSCredential]$Credential,

        [Parameter(ParameterSetName = 'Explicit')]
        [string]$Username,

        [Parameter(ParameterSetName = 'Explicit')]
        [SecureString]$Password,

        [string]$TotpSecret,

        [ValidateSet('PhoneAppOTP', 'PhoneAppNotification', 'OneWaySMS')]
        [string]$MfaMethod,

        [string]$TenantId,

        [ValidateRange(30, 1800)]
        [int]$TimeoutSeconds = 300,

        [string]$UserAgent = (Get-M365DefaultUserAgent),

        [switch]$SkipValidation
    )

    process {
        if (-not $Credential -and -not $Password) {
            $null = $PSBoundParameters.Remove('Credential')
            $null = $PSBoundParameters.Remove('Password')
            return Connect-M365Portal -PromptForCredential @PSBoundParameters
        }
        Connect-M365Portal @PSBoundParameters
    }
}
