Describe 'Test-M365AdminCopilotPromptImport' {
    BeforeAll {
        $manifest = Join-Path $PSScriptRoot '../../M365Internals/M365Internals.psd1'
        Import-Module $manifest -Force -ErrorAction Stop
        $fixture = Join-Path $PSScriptRoot '../fixtures/copilot-prompt-import/quoted.csv'
        $path = Join-Path $TestDrive 'prompts[1].csv'
        $header = 'Title,Display Prompt,Prompt Text,Locale,Task Type,Products'
        $row = 'Test,Display,Prompt,en-US,Analyze,Copilot work'
    }

    It 'exports the typed local command and accepts reordered columns and multiline CSV' {
        (Get-Module M365Internals).ExportedCommands.Keys | Should -Contain 'Test-M365AdminCopilotPromptImport'
        (Get-M365AdminCommandCatalog -CmdletName 'Test-M365AdminCopilotPromptImport').GroupKey | Should -Be 'AgentsAndCopilot'
        $result = Test-M365AdminCopilotPromptImport -LiteralPath $fixture
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CopilotPromptImportResult'
        $result.IsValid | Should -BeTrue
        $result.Issues.Count | Should -Be 0
    }

    It 'accepts a literal wildcard-looking name, CRLF, and no optional columns with <encoding>' -ForEach @(
        @{ encoding = 'utf8NoBOM' }
        @{ encoding = 'utf8BOM' }
    ) {
        Set-Content -LiteralPath $path -Value "${header}`r`n$row" -NoNewline -Encoding $encoding
        $before = Get-FileHash -LiteralPath $path
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).IsValid | Should -BeTrue
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'handles <case> without exposing CSV content' -ForEach @(
        @{ case = 'empty input'; content = ''; code = 'MissingHeader'; expectedRow = 1 }
        @{ case = 'header only'; content = '{header}'; code = 'MissingPromptRows'; expectedRow = 2 }
        @{ case = 'semicolon CSV'; content = 'Title;Display Prompt;Prompt Text;Locale;Task Type;Products'; code = 'UnsupportedColumn'; expectedRow = 1 }
        @{ case = 'an unsupported export column'; content = '{header},Last Updated,private-value{nl}{row},x,x'; code = 'UnsupportedColumn'; expectedRow = 1 }
        @{ case = 'a duplicate column'; content = '{header},Title'; code = 'DuplicateColumn'; expectedRow = 1 }
        @{ case = 'incorrect header casing'; content = 'title,Display Prompt,Prompt Text,Locale,Task Type,Products'; code = 'MissingColumn'; expectedRow = 1 }
        @{ case = 'an optional header with an extra Unicode character'; content = ('{header},Department' + [char]0xAD + '{nl}{row},x'); code = 'UnsupportedColumn'; expectedRow = 1 }
        @{ case = 'a short row'; content = '{header}{nl}Test,Display,private-value'; code = 'ColumnCountMismatch'; expectedRow = 2 }
        @{ case = 'a long row'; content = '{header}{nl}{row},private-value'; code = 'ColumnCountMismatch'; expectedRow = 2 }
        @{ case = 'a blank record'; content = '{header}{nl}{nl}{row}'; code = 'ColumnCountMismatch'; expectedRow = 2 }
        @{ case = 'blank required values'; content = '{header}{nl}Test,"  ",private-value,,Analyze,'; code = 'BlankRequiredField'; expectedRow = 2 }
        @{ case = 'an unquoted quote'; content = '{header}{nl}Te"st,Display,private-value,en-US,Analyze,Products'; code = 'MalformedCsv'; expectedRow = 2 }
        @{ case = 'an unterminated quote'; content = '{header}{nl}Test,Display,"private-value'; code = 'MalformedCsv'; expectedRow = 2 }
        @{ case = 'text after a closing quote'; content = '{header}{nl}Test,Display,"private-value"x,en-US,Analyze,Products'; code = 'MalformedCsv'; expectedRow = 2 }
        @{ case = 'a malformed record after a multiline prompt'; content = '{header}{nl}Test,Display,"one{nl}two",en-US,Analyze,Products{nl}"private-value'; code = 'MalformedCsv'; expectedRow = 3 }
    ) {
        $csv = $content.Replace('{header}', $header).Replace('{row}', $row).Replace('{nl}', "`n")
        [System.IO.File]::WriteAllText($path, $csv)
        $result = Test-M365AdminCopilotPromptImport -LiteralPath $path
        $result.IsValid | Should -BeFalse
        $result.Issues.Code | Should -Contain $code
        ($result.Issues | Where-Object Code -eq $code | Select-Object -First 1).Row | Should -Be $expectedRow
        $result | ConvertTo-Json -Depth 4 | Should -Not -Match 'private-value|Last Updated'
    }

    It 'rejects malformed UTF-8 even after a UTF-8 BOM' {
        $prefix = [Text.Encoding]::UTF8.GetBytes("$header`n$row")
        [System.IO.File]::WriteAllBytes($path, [byte[]](@(0xEF, 0xBB, 0xBF) + $prefix + @(0xC3, 0x28)))
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).Issues.Code | Should -Be 'InvalidUtf8'
    }

    It 'rejects a UTF-16 BOM instead of switching decoders' {
        Set-Content -LiteralPath $path -Value "$header`n$row" -Encoding Unicode
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).Issues.Code | Should -Be 'InvalidUtf8'
    }

    It 'accepts 100 prompts and reports the 101st logical prompt' {
        [System.IO.File]::WriteAllText($path, "$header`n" + "$row`n" * 100)
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).IsValid | Should -BeTrue
        [System.IO.File]::AppendAllText($path, $row)
        $issue = (Test-M365AdminCopilotPromptImport -LiteralPath $path).Issues[0]
        $issue.Code | Should -Be 'TooManyRows'
        $issue.Row | Should -Be 102
    }

    It 'accepts exact UTF-16 field limits and reports each exceeded limit' {
        $title = [char]::ConvertFromUtf32(0x1F600) * 17 + 'a'
        $display = 'b' * 132
        $prompt = 'c' * 8000
        $department = 'd' * 120
        $description = 'e' * 200
        $fullHeader = "$header,Department,Description"
        [System.IO.File]::WriteAllText($path, "$fullHeader`n$title,$display,$prompt,en-US,Analyze,Products,$department,$description")
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).IsValid | Should -BeTrue

        [System.IO.File]::WriteAllText($path, "$fullHeader`n${title}a,${display}b,${prompt}c,en-US,Analyze,Products,${department}d,${description}e")
        $issues = (Test-M365AdminCopilotPromptImport -LiteralPath $path).Issues
        $issues.Count | Should -Be 5
        $issues.Code | ForEach-Object { $_ | Should -Be 'FieldTooLong' }
        ($issues.Field -join ',') | Should -BeExactly 'Title,Display Prompt,Prompt Text,Department,Description'
    }

    It 'accepts exactly 5,000,000 bytes including BOM and rejects one more byte' {
        $prefix = "$header`n$row"
        $encoding = [Text.UTF8Encoding]::new($true)
        $room = 5000000 - $encoding.GetPreamble().Length - $encoding.GetByteCount($prefix)
        # Non-ASCII text distinguishes the file byte count from the character count.
        $suffix = ([string][char]0xE9) * [int][math]::Floor($room / 2) + 'a' * ($room % 2)
        [System.IO.File]::WriteAllText($path, $prefix + $suffix, $encoding)
        (Get-Item -LiteralPath $path).Length | Should -Be 5000000
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).IsValid | Should -BeTrue
        [System.IO.File]::AppendAllText($path, 'a')
        (Test-M365AdminCopilotPromptImport -LiteralPath $path).Issues.Code | Should -Be 'FileTooLarge'
    }

    It 'returns a structured error for a missing file without exposing its path' {
        $result = Test-M365AdminCopilotPromptImport -LiteralPath (Join-Path $TestDrive 'private-path.csv')
        $result.IsValid | Should -BeFalse
        $result.Issues.Code | Should -Be 'FileUnreadable'
        $result | ConvertTo-Json -Depth 4 | Should -Not -Match 'private-path'
    }

    It 'rejects directories' {
        (Test-M365AdminCopilotPromptImport -LiteralPath $TestDrive).Issues.Code | Should -Be 'FileUnreadable'
    }

    It 'accepts a symbolic link to a regular file on Linux' -Skip:(-not $IsLinux) {
        $link = Join-Path $TestDrive 'regular-link.csv'
        [System.IO.File]::CreateSymbolicLink($link, $fixture) | Out-Null
        (Test-M365AdminCopilotPromptImport -LiteralPath $link).IsValid | Should -BeTrue
    }

    It 'rejects a writerless FIFO and a symbolic link to it on Linux' -Skip:(-not $IsLinux) {
        $fifo = Join-Path $TestDrive 'private-fifo.csv'
        $link = Join-Path $TestDrive 'private-fifo-link.csv'
        & mkfifo -- $fifo
        $LASTEXITCODE | Should -Be 0
        [System.IO.File]::CreateSymbolicLink($link, $fifo) | Out-Null

        # Run each check in a child so a blocking open fails the test instead of hanging Pester.
        $script = Join-Path $TestDrive 'check-fifo.ps1'
        Set-Content -LiteralPath $script -Value @'
param($Manifest, $Path)
$ErrorActionPreference = 'Stop'
Import-Module $Manifest
$result = Test-M365AdminCopilotPromptImport -LiteralPath $Path
if ($result.IsValid -ne $false -or $result.Issues.Count -ne 1 -or
    $result.Issues[0].Code -ne 'FileUnreadable' -or
    ($result | ConvertTo-Json -Depth 4) -match 'private-fifo') {
    exit 1
}
'@
        foreach ($candidate in $fifo, $link) {
            $start = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh'))
            foreach ($argument in '-NoProfile', '-NonInteractive', '-File', $script, $manifest, $candidate) {
                $start.ArgumentList.Add($argument)
            }
            $child = [System.Diagnostics.Process]::Start($start)
            try {
                $child.WaitForExit(5000) | Should -BeTrue -Because 'the command must reject the FIFO before opening it'
                $child.ExitCode | Should -Be 0
            }
            finally {
                if (-not $child.HasExited) {
                    $child.Kill()
                }
                $child.Dispose()
            }
        }
    }
}
