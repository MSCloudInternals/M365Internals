<#
.SYNOPSIS
    Validates live Microsoft 365 settings writes in an authorized test tenant.
.DESCRIPTION
    Writes unchanged settings and checks both PassThru and a separate forced read.
    Temporarily changes Bing data collection, name pronunciation and pronouns.
    Attempts restoration even when a change throws. If restoration fails, check
    the tenant immediately. The JSON summary contains no setting values.
.PARAMETER AllowLiveWrites
    Explicitly permits real tenant reads and writes without confirmation prompts.
    Without this switch the script stops before creating artifacts or calling any getter.
.EXAMPLE
    ./build/live-validate-settings-write-cmdlets.ps1 -AllowLiveWrites

    Runs all checks in the connected test tenant and returns JSON only on success.
#>
[CmdletBinding()]
param (
    [switch]$AllowLiveWrites
)

if (-not $AllowLiveWrites) {
    throw 'Live settings validation requires -AllowLiveWrites.'
}

$ErrorActionPreference = 'Stop'
$artifactRoot = Join-Path (Join-Path $PSScriptRoot '..\TestResults') 'Artifacts'
$logPath = Join-Path $artifactRoot 'live-admin-write-expansion-log.md'
$resultPath = Join-Path $artifactRoot 'settings-write-validation.json'

$null = New-Item -Path $artifactRoot -ItemType Directory -Force

# Only a fully verified run may leave a success summary.
[System.IO.File]::Delete($resultPath)

function Get-ValidationValue {
    param ($Response, [string]$PropertyName, [switch]$Toggle)

    if ($null -eq $Response -or $Response.PSObject.TypeNames -contains 'M365Admin.UnavailableResult' -or
        ($Response.PSObject.BaseObject -isnot [System.Management.Automation.PSCustomObject] -and
         $Response -isnot [System.Collections.IDictionary])) {
        throw 'Expected an available settings object.'
    }

    $value = $Response.$PropertyName
    if ($null -eq $value -or ($Toggle -and $value -isnot [bool])) {
        throw 'Missing or invalid setting value.'
    }

    # Preserve empty and singleton arrays across the PowerShell pipeline.
    return ,$value
}

function ConvertTo-ValidationNode {
    param ($Value)

    $json = ConvertTo-Json -InputObject $Value -Depth 100 -WarningAction Stop -Compress
    return ,([System.Text.Json.Nodes.JsonNode]::Parse($json))
}

function Invoke-NoOpValidation {
    param (
        [Parameter(Mandatory)]
        [string]$Label,

        [Parameter(Mandatory)]
        [scriptblock]$Getter,

        [Parameter(Mandatory)]
        [scriptblock]$Setter,

        [Parameter(Mandatory)]
        [string]$PropertyName
    )

    $stage = 'baseline'
    try {
        $value = Get-ValidationValue (& $Getter) $PropertyName
        $expected = ConvertTo-ValidationNode $value

        $stage = 'PassThru'
        $returned = Get-ValidationValue (& $Setter $value) $PropertyName
        if (-not [System.Text.Json.Nodes.JsonNode]::DeepEquals($expected, (ConvertTo-ValidationNode $returned))) {
            throw 'Unexpected setter readback.'
        }

        $stage = 'forced readback'
        $actual = Get-ValidationValue (& $Getter) $PropertyName
        if (-not [System.Text.Json.Nodes.JsonNode]::DeepEquals($expected, (ConvertTo-ValidationNode $actual))) {
            throw 'Unexpected getter readback.'
        }
    }
    catch {
        # Maintainer tooling can persist exception messages. Keep service details out.
        throw "$Label.$PropertyName failed during $stage."
    }

    Add-Content -LiteralPath $logPath -Value "- $Label.$PropertyName verified unchanged."
    return [pscustomobject]@{
        Label = $Label
        ValidationType = 'NoOp'
        PropertyName = $PropertyName
    }
}

function Invoke-ReversibleToggleValidation {
    param (
        [Parameter(Mandatory)]
        [string]$Label,

        [Parameter(Mandatory)]
        [scriptblock]$Getter,

        [Parameter(Mandatory)]
        [scriptblock]$Setter,

        [Parameter(Mandatory)]
        [string]$PropertyName,

        [int]$SleepSeconds = 5
    )

    try {
        $original = Get-ValidationValue (& $Getter) $PropertyName -Toggle
    }
    catch {
        throw "$Label.$PropertyName requires an available Boolean baseline."
    }

    $target = -not $original
    try {
        $null = & $Setter $target
        Start-Sleep -Seconds $SleepSeconds
        $updated = Get-ValidationValue (& $Getter) $PropertyName -Toggle
        if ($updated -ne $target) {
            throw 'Unexpected change readback.'
        }
    }
    catch {
        throw "$Label.$PropertyName change failed or could not be verified."
    }
    finally {
        # A failed request may already have changed the tenant.
        try {
            $null = & $Setter $original
            Start-Sleep -Seconds $SleepSeconds
            $restored = Get-ValidationValue (& $Getter) $PropertyName -Toggle
            if ($restored -ne $original) {
                throw 'Unexpected restore readback.'
            }
        }
        catch {
            throw "$Label.$PropertyName restoration failed or could not be verified. Check the tenant immediately."
        }
    }

    Add-Content -LiteralPath $logPath -Value "- $Label.$PropertyName verified changed and restored."
    return [pscustomobject]@{
        Label = $Label
        ValidationType = 'Toggle'
        PropertyName = $PropertyName
    }
}

$results = @()

$results += Invoke-NoOpValidation -Label 'CompanyHelpDesk' -Getter {
    Get-M365AdminCompanySetting -Name HelpDesk -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name HelpDesk -Settings @{ CustomSupportEnabled = $Value } -PassThru -Confirm:$false
} -PropertyName 'CustomSupportEnabled'

$results += Invoke-NoOpValidation -Label 'CompanyProfile' -Getter {
    Get-M365AdminCompanySetting -Name Profile -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name Profile -Settings @{ Name = $Value } -PassThru -Confirm:$false
} -PropertyName 'Name'

$results += Invoke-NoOpValidation -Label 'CompanyReleaseTrack' -Getter {
    Get-M365AdminCompanySetting -Name ReleaseTrack -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name ReleaseTrack -Settings @{ ReleaseTrack = $Value } -PassThru -Confirm:$false
} -PropertyName 'ReleaseTrack'

$results += Invoke-NoOpValidation -Label 'CompanySendFromAddress' -Getter {
    Get-M365AdminCompanySetting -Name SendFromAddress -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name SendFromAddress -Settings @{ ServiceEnabled = $Value } -PassThru -Confirm:$false
} -PropertyName 'ServiceEnabled'

$results += Invoke-NoOpValidation -Label 'CompanyTheme' -Getter {
    Get-M365AdminCompanySetting -Name Theme -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name Theme -Settings @{ ShowMeControl = $Value } -PassThru -Confirm:$false
} -PropertyName 'ShowMeControl'

$results += Invoke-NoOpValidation -Label 'CompanyTile' -Getter {
    Get-M365AdminCompanySetting -Name Tile -Force
} -Setter {
    param($Value)
    Set-M365AdminCompanySetting -Name Tile -Settings @{ Tiles = $Value } -PassThru -Confirm:$false
} -PropertyName 'Tiles'

$results += Invoke-ReversibleToggleValidation -Label 'SecurityBingDataCollection' -Getter {
    Get-M365AdminSecuritySetting -Name BingDataCollection -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name BingDataCollection -Settings @{ IsBingDataCollectionConsented = $Value } -Confirm:$false
} -PropertyName 'IsBingDataCollectionConsented'

$results += Invoke-NoOpValidation -Label 'SecurityDataAccess' -Getter {
    Get-M365AdminSecuritySetting -Name DataAccess -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name DataAccess -Settings @{ RequireApproval = $Value } -PassThru -Confirm:$false
} -PropertyName 'RequireApproval'

$results += Invoke-NoOpValidation -Label 'SecurityGuestUserPolicy' -Getter {
    Get-M365AdminSecuritySetting -Name GuestUserPolicy -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name GuestUserPolicy -Settings @{ AllowGuestInvitations = $Value } -PassThru -Confirm:$false
} -PropertyName 'AllowGuestInvitations'

$results += Invoke-NoOpValidation -Label 'SecurityO365GuestUser' -Getter {
    Get-M365AdminSecuritySetting -Name O365GuestUser -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name O365GuestUser -Settings @{ AllowGuestAccess = $Value } -PassThru -Confirm:$false
} -PropertyName 'AllowGuestAccess'

$results += Invoke-NoOpValidation -Label 'SecurityPasswordPolicy' -Getter {
    Get-M365AdminSecuritySetting -Name PasswordPolicy -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name PasswordPolicy -Settings @{ NotificationDays = $Value } -PassThru -Confirm:$false
} -PropertyName 'NotificationDays'

$results += Invoke-NoOpValidation -Label 'SecurityPrivacyPolicy' -Getter {
    Get-M365AdminSecuritySetting -Name PrivacyPolicy -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name PrivacyPolicy -Settings @{ PrivacyStatement = $Value } -PassThru -Confirm:$false
} -PropertyName 'PrivacyStatement'

$results += Invoke-NoOpValidation -Label 'SecurityTenantLockbox' -Getter {
    Get-M365AdminSecuritySetting -Name TenantLockbox -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name TenantLockbox -Settings @{ EnabledTenantLockbox = $Value } -PassThru -Confirm:$false
} -PropertyName 'EnabledTenantLockbox'

$results += Invoke-NoOpValidation -Label 'SecurityDefaults' -Getter {
    Get-M365AdminSecuritySetting -Name SecurityDefaults -Force
} -Setter {
    param($Value)
    Set-M365AdminSecuritySetting -Name SecurityDefaults -Settings @{ isEnabled = $Value } -PassThru -Confirm:$false
} -PropertyName 'isEnabled'

$results += Invoke-ReversibleToggleValidation -Label 'PeopleNamePronunciation' -Getter {
    Get-M365AdminPeopleSetting -Name NamePronunciation -Force
} -Setter {
    param($Value)
    Set-M365AdminPeopleSetting -Name NamePronunciation -Settings @{ isEnabledInOrganization = $Value } -Confirm:$false
} -PropertyName 'isEnabledInOrganization'

$results += Invoke-ReversibleToggleValidation -Label 'PeoplePronouns' -Getter {
    Get-M365AdminPeopleSetting -Name Pronouns -Force
} -Setter {
    param($Value)
    Set-M365AdminPeopleSetting -Name Pronouns -Settings @{ isEnabledInOrganization = $Value } -Confirm:$false
} -PropertyName 'isEnabledInOrganization'

$results += Invoke-NoOpValidation -Label 'Microsoft365GroupGuestAccess' -Getter {
    Get-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Force
} -Setter {
    param($Value)
    Set-M365AdminMicrosoft365GroupSetting -Name GuestAccess -Settings @{ AllowGuestAccess = $Value } -PassThru -Confirm:$false
} -PropertyName 'AllowGuestAccess'

$results += Invoke-NoOpValidation -Label 'Microsoft365GroupGuestUserPolicy' -Getter {
    Get-M365AdminMicrosoft365GroupSetting -Name GuestUserPolicy -Force
} -Setter {
    param($Value)
    Set-M365AdminMicrosoft365GroupSetting -Name GuestUserPolicy -Settings @{ AllowGuestInvitations = $Value } -PassThru -Confirm:$false
} -PropertyName 'AllowGuestInvitations'

$summary = [pscustomobject]@{
    ValidatedAt = (Get-Date).ToUniversalTime().ToString('o')
    Results = $results
}

$json = $summary | ConvertTo-Json -Depth 10
Set-Content -LiteralPath $resultPath -Value $json
$json
