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

function Update-CmdletApiMappings {
    param([object[]]$Cmdlets, $Registry)

    # The Chromium seed selects the supported routes, aliases and first-match order.
    # A setting definition alone does not specify a browser binding or a preferred alias.
    $path = Join-Path $repoRoot 'M365Ray/CmdletApiMapping.json'
    $getters = $Cmdlets.Name -like 'Get-*'
    $mappings = [ordered]@{}
    $removed = 0
    if (Test-Path -LiteralPath $path) {
        $seed = (Get-Content -LiteralPath $path -Raw).TrimStart([char]0xFEFF) | ConvertFrom-Json -DateKind String
        foreach ($entry in $seed) {
            if ($entry.Cmdlet -notin $getters) {
                $removed++
                continue
            }
            $mappings["$($entry.Cmdlet)|$($entry.ApiUri)"] = ConvertTo-PortalSurfaceOrderedData $entry
        }
    }

    # Registry fields replace whole bindings. Keep unspecified seed fields and
    # append missing overrides in key order without moving existing entries.
    $overrides = @{}
    foreach ($entry in Convert-PortalSurfaceRegistryToCmdletApiMappings -ValidatedRegistry $Registry) {
        $overrides["$($entry.Cmdlet)|$($entry.ApiUri)"] = $entry
    }
    $added = 0
    $updated = 0
    foreach ($key in $overrides.Keys | Sort-Object) {
        $override = $overrides[$key]
        $existing = $mappings[$key]
        if (!$existing) {
            $mappings[$key] = $override
            $added++
            continue
        }

        $merged = [ordered]@{ Cmdlet = $existing.Cmdlet; ApiUri = $existing.ApiUri }
        foreach ($field in 'Method', 'Parameters', 'SwitchParameters', 'MatchBodyIncludes') {
            if ($override.Contains($field)) { $merged[$field] = $override[$field] }
            elseif ($existing.Contains($field)) { $merged[$field] = $existing[$field] }
        }
        if (($merged | ConvertTo-Json -Depth 20 -Compress) -cne ($existing | ConvertTo-Json -Depth 20 -Compress)) {
            $updated++
        }
        $mappings[$key] = $merged
    }

    Sync-BrowserDataFile -Path $path -Values @($mappings.Values)
    Write-Host "API mappings: $($mappings.Count) total ($added new, $updated updated, $removed removed)" -ForegroundColor Green
}

function Sync-BrowserDataFile {
    param([string]$Path, [object[]]$Values)

    # Preserve formatting only for strictly valid JSON with the same values.
    $current = if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path -Raw }
    $existing = $null
    if (![string]::IsNullOrWhiteSpace($current) -and (Test-Json -Json $current -ErrorAction SilentlyContinue)) {
        try {
            $existing = ConvertFrom-Json -InputObject $current -NoEnumerate -DateKind String -ErrorAction Stop
        }
        catch {
            Write-Verbose "Regenerating invalid JSON in $Path"
        }
    }
    if ((ConvertTo-Json -InputObject $existing -Depth 20 -Compress) -cne
        (ConvertTo-Json -InputObject $Values -Depth 20 -Compress)) {
        Write-TextFile $Path (ConvertTo-Json -InputObject $Values -Depth 20)
    }
}

$cmdlets = @(Get-PublicCmdletMetadata | Sort-Object Name)
if (!$cmdlets.Count) {
    throw "No public cmdlet files were found under '$functionsPath'."
}

$registry = Get-PortalSurfaceRegistry -RepositoryRoot $repoRoot
Write-Host ("Discovered {0} public cmdlets." -f $cmdlets.Count) -ForegroundColor Cyan
Update-ReadmeCmdletTable -Path (Join-Path $repoRoot 'README.md') -Cmdlets $cmdlets
Update-ReadmeCmdletTable -Path (Join-Path $moduleRoot 'README.md') -Cmdlets $cmdlets
Update-FunctionsToExport -Path (Join-Path $moduleRoot 'M365Internals.psd1') -Cmdlets $cmdlets
Update-CmdletApiMappings -Cmdlets $cmdlets -Registry $registry
$prefixes = @(Get-PortalSurfaceTrackedRequestPrefixes -ValidatedRegistry $registry)
Sync-BrowserDataFile -Path (Join-Path $repoRoot 'M365Ray/TrackedRequestPrefixes.json') -Values $prefixes
Write-Host "Tracked request prefixes: $($prefixes.Count) total" -ForegroundColor Green

foreach ($asset in 'CmdletApiMapping.json', 'TrackedRequestPrefixes.json', 'panel.js', 'panel.css', 'devtools.js') {
    $source = Join-Path $repoRoot "M365Ray/$asset"
    $destination = Join-Path $repoRoot "M365Ray Firefox/$asset"
    if (!(Test-Path -LiteralPath $destination) -or (Get-FileHash -LiteralPath $destination).Hash -ne (Get-FileHash -LiteralPath $source).Hash) {
        Copy-Item -LiteralPath $source -Destination $destination
    }
}
Write-Host 'Cmdlet documentation synchronization complete.' -ForegroundColor Green
