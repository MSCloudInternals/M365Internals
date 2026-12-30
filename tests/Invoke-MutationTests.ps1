# Run only against temporary module copies. Each mutation must break its intended assertion.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$mutations = @(
    @{
        File = 'functions/Get-M365AdminIntegratedAppSetting.ps1'
        Original = 'CacheKey "M365AdminIntegratedAppSetting:$Name" -Force:$Force'
        Replacement = 'CacheKey "M365AdminIntegratedAppSetting:$Name" -Force:$RawJson'
        Suite = 'Get-M365AdminIntegratedAppSetting'
        Test = 'refreshes BlockedApps only on Force*'
    }
    @{
        File = 'internal/functions/M365AdminOutput.ps1'
        Original = "Key = 'Items'; Value = @(`$InputObject)"
        Replacement = "Key = 'Items'; Value = `$InputObject[0]"
        Suite = 'Get-M365AdminOutputContracts'
        Test = 'keeps JSON * as Items without array metadata'
    }
    @{
        File = 'functions/Get-M365AdminSearchSetting.ps1'
        Original = '= $settings.Count'
        Replacement = '= $rows.Count'
        Suite = 'Get-M365AdminSearchSetting.Configurations'
        Test = 'filters only the default list and preserves mixed inventory in Default output'
    }
)

$probe = {
    param($Module, $Suite, $Test, $Phase)
    $ErrorActionPreference = 'Stop'
    Import-Module Pester -RequiredVersion 6.2.0
    Import-Module $Module
    $result = Invoke-Pester -Path $Suite -PassThru -Output None
    if ($result.FailedContainers.Count -or $result.FailedBlocks.Count) { throw "Suite error in $Suite" }
    $target = @($result.Tests | Where-Object ExpandedName -like $Test)
    if (!$target.Count) { throw "Missing target test $Test" }
    if ($Phase -eq 'control') {
        if ($result.Result -ne 'Passed' -or $target.Result -ne 'Passed') { throw "Unmodified suite failed in $Suite" }
    }
    else {
        $failures = $target | Where-Object Result -eq 'Failed'
        if (!$failures) { throw "Mutation survived in $Suite" }
        foreach ($failure in $failures) {
            if ($failure.ErrorRecord.FullyQualifiedErrorId -notcontains 'PesterAssertionFailed') {
                throw "Unexpected error in $($failure.ExpandedName) $($failure.ErrorRecord)"
            }
            Write-Host "Detected by $($failure.ExpandedName)"
        }
    }
}

$pwsh = (Get-Process -Id $PID).Path
$temporary = [IO.Directory]::CreateTempSubdirectory('m365-mutations-')
try {
    foreach ($case in $mutations) {
        $module = Join-Path $temporary.FullName $case.Suite
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../M365Internals') -Destination $module -Recurse
        $file = Join-Path $module $case.File
        $source = Get-Content -LiteralPath $file -Raw
        if ($source.Split([string]$case.Original, [StringSplitOptions]::None).Count -ne 2) {
            throw "Expected exactly one mutation site in $($case.File). Review this case."
        }
        $manifest = Join-Path $module 'M365Internals.psd1'
        $suite = Join-Path $PSScriptRoot "functions/$($case.Suite).Tests.ps1"
        foreach ($phase in 'control', 'mutated') {
            if ($phase -eq 'mutated') {
                Set-Content -LiteralPath $file -Value $source.Replace($case.Original, $case.Replacement) -NoNewline -Encoding utf8BOM
            }
            & $pwsh -NoProfile -NonInteractive -CommandWithArgs $probe.ToString() $manifest $suite $case.Test $phase
            if ($LASTEXITCODE) { throw "$phase run failed for $suite" }
        }
    }
}
finally {
    Remove-Item -LiteralPath $temporary.FullName -Recurse -Force
}
