BeforeDiscovery {
    $global:__pester_data.ScriptAnalyzer = [System.Collections.Generic.List[object]]::new()
    $root = Join-Path $PSScriptRoot '../../M365Internals'
    $files = foreach ($folder in 'functions', 'internal/functions') {
        foreach ($file in Get-ChildItem (Join-Path $root $folder) -Recurse -File -Filter '*.ps1' -ErrorAction Stop) {
            @{ Path = $file.FullName; Name = "$folder/$($file.Name)" }
        }
    }
    if (!$files) { throw 'No command files found for analysis.' }
}

Describe 'PowerShell static analysis' {
    It '<Name> has no analyzer findings' -ForEach $files {
        # FileIntegrity and ShouldProcess check these separately.
        $issues = Invoke-ScriptAnalyzer -Path $Path -ExcludeRule PSAvoidTrailingWhitespace, PSShouldProcess -ErrorAction Stop
        $messages = foreach ($issue in $issues) {
            $global:__pester_data.ScriptAnalyzer.Add($issue)
            "$($issue.RuleName) at $($issue.Line):$($issue.Column) $($issue.Message)"
        }
        $messages | Should -BeNullOrEmpty
    }
}
