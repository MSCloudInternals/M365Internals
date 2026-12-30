BeforeDiscovery {
    $root = (Resolve-Path "$PSScriptRoot/../..").Path
    $files = foreach ($entry in Get-ChildItem -LiteralPath $root -Exclude tests, TestResults, node_modules) {
        foreach ($file in Get-ChildItem -LiteralPath $entry.FullName -Recurse -File -ErrorAction Stop) {
            if ($file.Name -notlike '*.ps1' -and $file.Name -notlike '*.help.txt') { continue }
            if ($file.FullName -match '[/\\]node_modules[/\\]') { continue }
            @{ Path = $file.FullName; Name = [IO.Path]::GetRelativePath($root, $file.FullName) }
        }
    }
    if (!$files) { throw 'No scripts found for integrity checks.' }
}

Describe 'Module and repository files' {
    BeforeAll {
        $banned = @(
            'Write-Output', 'Get-WmiObject', 'Invoke-WmiMethod', 'Register-WmiEvent',
            'Remove-WmiObject', 'Set-WmiInstance', 'Get-EventLog', 'Clear-Host', 'Set-Location',
            'Get-Variable', 'Set-Variable', 'Clear-Variable', 'Remove-Variable', 'New-Variable',
            'Invoke-Expression'
        )
    }

    It '<Name> has valid encoding, whitespace and PowerShell syntax' -ForEach $files {
        $issues = @(
            $prefix = Get-Content -LiteralPath $Path -AsByteStream -TotalCount 3 -ReadCount 3 -ErrorAction Stop
            if (($prefix -join ',') -ne '239,187,191') { 'Missing UTF-8 BOM' }
            foreach ($match in Select-String -LiteralPath $Path -Pattern '\S\s+$' -ErrorAction Stop) {
                "Trailing whitespace at line $($match.LineNumber)"
            }
            if ($Name -like '*.ps1') {
                $tokens = $errors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
                foreach ($errorRecord in $errors) {
                    "Line $($errorRecord.Extent.StartLineNumber) $($errorRecord.Message)"
                }
                foreach ($token in $tokens) {
                    if ($token.Text -in $banned) {
                        "Disallowed $($token.Text) at line $($token.Extent.StartLineNumber)"
                    }
                }
            }
        )
        $issues | Should -BeNullOrEmpty
    }
}
