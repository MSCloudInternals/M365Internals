[CmdletBinding()]
param(
    [string]$RepositoryRoot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 1.0

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = Split-Path -Parent $PSScriptRoot
}

$repoRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$moduleRoot = Join-Path $repoRoot 'M365Internals'
$functionsPath = Join-Path $moduleRoot 'functions'

. (Join-Path $PSScriptRoot 'PortalSurfaceRegistry.ps1')
. (Join-Path $moduleRoot 'internal/functions/M365AdminCommandCatalog.ps1')

function Write-TextFile {
    param([string]$Path, [string]$Content)

    # Preserve existing UTF-8 BOMs and the repository convention for the manifest.
    $bom = [IO.Path]::GetExtension($Path) -eq '.psd1'
    if (!$bom -and (Test-Path -LiteralPath $Path)) {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    }
    [IO.File]::WriteAllText($Path, $Content, [Text.UTF8Encoding]::new($bom))
}

function Get-PublicCmdletMetadata {
    foreach ($file in Get-ChildItem -LiteralPath $functionsPath -Filter '*.ps1' | Sort-Object Name) {
        $content = Get-Content -LiteralPath $file.FullName -Raw
        $name = [regex]::Match($content, 'function\s+([A-Za-z0-9-]+)\s*\{').Groups[1].Value
        if (!$name) {
            Write-Warning "Skipping '$($file.Name)' because the function name could not be determined."
            continue
        }

        $synopsis = [regex]::Match($content, '(?ms)\.SYNOPSIS\s*(.+?)(?=\r?\n\s*\.[A-Z]+|\r?\n\s*\r?\n)').Groups[1].Value
        [pscustomobject]@{
            Name = $name
            Group = Get-M365AdminCommandCatalogGroupName -CmdletName $name
            Synopsis = (($synopsis -replace '\r?\n\s*', ' ') -replace '\s{2,}', ' ').Trim()
        }
    }
}

function Update-ReadmeCmdletTable {
    param([string]$Path, [object[]]$Cmdlets)

    $content = Get-Content -LiteralPath $Path -Raw
    $newLine = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [regex]::Split($content.TrimEnd("`r", "`n"), '\r?\n')
    $start = [Array]::IndexOf($lines, '## Available Cmdlets')
    if ($start -lt 0) {
        Write-Warning "Could not find an 'Available Cmdlets' section in '$Path'."
        return
    }

    # Preserve curated descriptions independently in each README.
    $descriptions = @{}
    for ($end = $start + 1; $end -lt $lines.Count -and $lines[$end] -notmatch '^##\s'; $end++) {
        if ($lines[$end] -match '^\|\s*([^|]+?)\s*\|\s*(.+?)\s*\|$') {
            $descriptions[$Matches[1].Trim()] = $Matches[2].Trim()
        }
    }

    $updatedLines = @(
        if ($start -gt 0) { $lines[0..($start - 1)] }
        '## Available Cmdlets'
        ''
        foreach ($group in Get-M365AdminCommandCatalogGroupDefinitions | Sort-Object Order) {
            $members = $Cmdlets.Where({ $_.Group -eq $group.Name })
            if (!$members.Count) { continue }
            "### $($group.Title)"
            ''
            if (![string]::IsNullOrWhiteSpace($group.Description)) {
                $group.Description
                ''
            }
            '| Cmdlet | Description |'
            '| --- | --- |'
            foreach ($cmdlet in $members) {
                $description = $descriptions[$cmdlet.Name]
                if (!$description) { $description = $cmdlet.Synopsis }
                if (!$description) { $description = 'TODO: Add description' }
                "| $($cmdlet.Name) | $description |"
            }
            ''
        }
        if ($end -lt $lines.Count) { $lines[$end..($lines.Count - 1)] }
        if ($content.EndsWith("`n")) { '' }
    )
    $updated = $updatedLines -join $newLine
    if ($updated -cne $content) { Write-TextFile $Path $updated }
}

function Update-FunctionsToExport {
    param([string]$Path, [object[]]$Cmdlets)

    $content = Get-Content -LiteralPath $Path -Raw
    $newLine = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
    $items = foreach ($cmdlet in $Cmdlets) { "        '$($cmdlet.Name)'" }
    $exports = '    FunctionsToExport = @(', ($items -join ",$newLine"), '    )', '', '$1' -join $newLine
    $pattern = '(?ms)^\s*FunctionsToExport\s*=\s*@\(.+?\)\s*\r?\n\r?\n(\s*PrivateData\s*=\s*@\{)'
    $updated = [regex]::Replace($content, $pattern, $exports, 1)
    if ($updated -cne $content) { Write-TextFile $Path $updated }
}

function Sync-BrowserDataFile {
    param([string]$FileName, [object[]]$Values, [switch]$Bom)

    # Both packages use LF with no trailing newline. Only the mapping has a BOM.
    $json = (ConvertTo-Json -InputObject $Values -Depth 20).Replace("`r`n", "`n")
    $encoding = [Text.UTF8Encoding]::new($Bom.IsPresent)
    [byte[]]$bytes = $encoding.GetPreamble() + $encoding.GetBytes($json)
    foreach ($package in 'M365Ray', 'M365Ray Firefox') {
        $path = Join-Path $repoRoot "$package/$FileName"
        if (!(Test-Path -LiteralPath $path) -or ![Linq.Enumerable]::SequenceEqual($bytes, [IO.File]::ReadAllBytes($path))) {
            [IO.File]::WriteAllBytes($path, $bytes)
        }
    }
}

$cmdlets = @(Get-PublicCmdletMetadata | Sort-Object Name)
if (!$cmdlets.Count) {
    throw "No public cmdlet files were found under '$functionsPath'."
}

$registry = Get-PortalSurfaceRegistry -RepositoryRoot $repoRoot
$mappings = @(Convert-PortalSurfaceRegistryToCmdletApiMappings -ValidatedRegistry $registry)
$getters = $cmdlets.Name -like 'Get-*'
foreach ($mapping in $mappings) {
    if ($mapping.Cmdlet -notin $getters) {
        throw "CmdletMappingOverrides references missing exported getter '$($mapping.Cmdlet)' for '$($mapping.ApiUri)'."
    }
}
$prefixes = @(Get-PortalSurfaceTrackedRequestPrefixes -ValidatedRegistry $registry)

Write-Host ("Discovered {0} public cmdlets." -f $cmdlets.Count) -ForegroundColor Cyan
Update-ReadmeCmdletTable -Path (Join-Path $repoRoot 'README.md') -Cmdlets $cmdlets
Update-ReadmeCmdletTable -Path (Join-Path $moduleRoot 'README.md') -Cmdlets $cmdlets
Update-FunctionsToExport -Path (Join-Path $moduleRoot 'M365Internals.psd1') -Cmdlets $cmdlets
Sync-BrowserDataFile -FileName 'CmdletApiMapping.json' -Values $mappings -Bom
Sync-BrowserDataFile -FileName 'TrackedRequestPrefixes.json' -Values $prefixes
Write-Host "API mappings: $($mappings.Count) total" -ForegroundColor Green
Write-Host "Tracked request prefixes: $($prefixes.Count) total" -ForegroundColor Green

foreach ($asset in 'panel.js', 'panel.css', 'devtools.js') {
    $source = Join-Path $repoRoot "M365Ray/$asset"
    $destination = Join-Path $repoRoot "M365Ray Firefox/$asset"
    if (!(Test-Path -LiteralPath $destination) -or (Get-FileHash -LiteralPath $destination).Hash -ne (Get-FileHash -LiteralPath $source).Hash) {
        Copy-Item -LiteralPath $source -Destination $destination
    }
}
Write-Host 'Cmdlet documentation synchronization complete.' -ForegroundColor Green
