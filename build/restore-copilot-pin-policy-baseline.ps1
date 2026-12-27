# WARNING: Restoration can overwrite the live tenant Copilot pin policy.
[CmdletBinding()]
param (
    [switch]$AllowLiveWrites
)

if (-not $AllowLiveWrites) {
    throw 'Live tenant writes require -AllowLiveWrites.'
}

$artifactRoot = Join-Path (Join-Path $PSScriptRoot '..\TestResults') 'Artifacts'
$logPath = Join-Path $artifactRoot 'live-admin-write-expansion-log.md'

$null = New-Item -Path $artifactRoot -ItemType Directory -Force

function Add-RunLog {
    param (
        [Parameter(Mandatory)]
        [string]$Message
    )

    Add-Content -Path $logPath -Value $Message
}

Import-Module (Join-Path $PSScriptRoot '..\M365Internals\M365Internals.psd1') -Force
$null = Connect-M365Portal -SSO -Visible -ErrorAction Stop
$identity = Test-M365PortalIdentity -ErrorAction Stop
if ($identity.AccountVerification -ne 'Verified' -or $identity.ResourceTenantVerification -ne 'Verified') {
    throw 'Unable to verify the portal account and tenant.'
}

$ErrorActionPreference = 'Stop'

function Get-VerifiedPinPolicy {
    $policy = Get-M365AdminCopilotPinPolicy -Force
    $value = $policy.CopilotPinningPolicy
    if ($policy -is [array] -or $policy.PSObject.TypeNames -contains 'M365Admin.UnavailableResult' -or
        ($value -isnot [int] -and $value -isnot [long]) -or $value -notin 0, 1) {
        throw 'Invalid Copilot pin policy.'
    }
    return $value
}

try {
    $current = Get-VerifiedPinPolicy
}
catch {
    throw 'Copilot pin policy requires an integer baseline of 0 or 1.'
}

if ($current -eq 0) {
    try {
        $null = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 1 } -Confirm:$false
        Start-Sleep -Seconds 5
        if ((Get-VerifiedPinPolicy) -ne 1) {
            throw 'Unexpected restoration readback.'
        }
    }
    catch {
        throw 'Copilot pin policy restoration failed or could not be verified. Check the tenant immediately.'
    }
}

Add-RunLog '- Copilot pin policy baseline verified.'
[pscustomobject]@{ CopilotVerified = $true } | ConvertTo-Json
