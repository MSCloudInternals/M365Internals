# WARNING: Validation changes live tenant policies. Restoration can fail.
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

function Invoke-PolicyValidation {
    param ([string]$Property, [scriptblock]$Getter, [scriptblock]$Setter)

    $validateValue = {
        param ($Policy)
        $value = $Policy.$Property
        # JSON integers may be Int64. Reject coercible strings, Booleans and missing values.
        if ($Policy -is [array] -or $Policy.PSObject.TypeNames -contains 'M365Admin.UnavailableResult' -or
            ($value -isnot [int] -and $value -isnot [long]) -or $value -notin 0, 1) {
            throw 'Invalid policy value.'
        }
        return $value
    }

    try {
        $original = & $validateValue (& $Getter)
    }
    catch {
        throw "$Property requires an integer baseline of 0 or 1."
    }

    $target = 1 - $original
    try {
        $null = & $Setter $target
        Start-Sleep -Seconds 5
        if ((& $validateValue (& $Getter)) -ne $target) {
            throw 'Unexpected update readback.'
        }
    }
    catch {
        throw "$Property update failed or could not be verified."
    }
    finally {
        # The update may have reached the tenant even if the setter threw.
        try {
            $null = & $Setter $original
            Start-Sleep -Seconds 5
            if ((& $validateValue (& $Getter)) -ne $original) {
                throw 'Unexpected restoration readback.'
            }
        }
        catch {
            throw "$Property restoration failed or could not be verified. Check the tenant immediately."
        }
    }

    Add-RunLog "- $Property update and restoration verified."
}

Invoke-PolicyValidation -Property 'FrontierPolicy' -Getter {
    Get-M365AdminAgentFrontierAccess -Force
} -Setter {
    param ($Value)
    Set-M365AdminAgentFrontierAccess -Settings @{ FrontierPolicy = $Value } -Confirm:$false
}

Invoke-PolicyValidation -Property 'CopilotPinningPolicy' -Getter {
    Get-M365AdminCopilotPinPolicy -Force
} -Setter {
    param ($Value)
    Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = $Value } -Confirm:$false
}

[pscustomobject]@{
    FrontierVerified = $true
    CopilotVerified = $true
} | ConvertTo-Json
