function Test-M365AdminCopilotPromptImport {
    <#
    .SYNOPSIS
        Checks a local organizational Copilot prompt import CSV.

    .DESCRIPTION
        Validates comma-delimited UTF-8 CSV with an optional UTF-8 BOM, exact template column
        names in any order, required values, and Microsoft-documented row and field limits.
        Department and Description are optional columns. Required values containing only
        whitespace are treated as blank. Remove export-only columns such as Last Updated
        before checking an export. Blank records count as rows.

        The local size limit is 5,000,000 bytes, including any BOM. Field lengths count .NET
        UTF-16 code units, including spaces and line breaks. Supplementary Unicode characters
        count as two units. Microsoft does not specify these counting conventions.

        Use the admin center import preview to verify supported Locale, Task Type, and Products
        values and tenant-specific import eligibility.

    .PARAMETER LiteralPath
        Literal path to a regular local CSV file. Symbolic links are checked against
        their final target.

    .EXAMPLE
        Test-M365AdminCopilotPromptImport -LiteralPath './prompt-import-template.csv'

        Checks the CSV locally and returns its validity and any issues.

    .OUTPUTS
        M365Admin.CopilotPromptImportResult
        IsValid indicates whether the file passes preflight. Issues contain a Code and, where
        applicable, a one-based logical Row (header = 1), one-based ColumnIndex, known Field,
        or Limit. Parsing stops at a malformed record or the first row beyond the limit.

    .LINK
        https://learn.microsoft.com/en-us/copilot/manage/organizational-prompts#import-prompts-in-bulk
    #>
    [CmdletBinding()]
    [OutputType('M365Admin.CopilotPromptImportResult')]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $issues = [System.Collections.Generic.List[object]]::new()
    $result = [pscustomobject]@{
        PSTypeName = 'M365Admin.CopilotPromptImportResult'
        IsValid = $false
        Issues = $issues
    }

    $byteLimit = 5000000
    $stream = $null
    try {
        $provider = $null
        $drive = $null
        $path = $PSCmdlet.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $LiteralPath, [ref]$provider, [ref]$drive
        )
        if ($provider.Name -ne 'FileSystem') {
            $issues.Add([pscustomobject]@{ Code = 'FileUnreadable' })
            return $result
        }

        $item = Get-Item -LiteralPath "FileSystem::$path" -Force -ErrorAction Stop
        if ($item.LinkTarget) {
            $target = $item.ResolveLinkTarget($true)
            $item = Get-Item -LiteralPath "FileSystem::$($target.FullName)" -Force -ErrorAction Stop
        }

        # On Unix, FileInfo also represents special files such as FIFOs, whose open can block.
        if ($item -isnot [System.IO.FileInfo] -or (-not $IsWindows -and $item.UnixStat.ItemType -ne 'File')) {
            $issues.Add([pscustomobject]@{ Code = 'FileUnreadable' })
            return $result
        }

        $stream = [System.IO.File]::OpenRead($item.FullName)
        if ($stream.Length -gt $byteLimit) {
            $issues.Add([pscustomobject]@{ Code = 'FileTooLarge'; Limit = $byteLimit })
            return $result
        }

        # Bound the read even if the file grows after checking its length.
        $bytes = [byte[]]::new($byteLimit + 1)
        $byteCount = 0
        do {
            $read = $stream.Read($bytes, $byteCount, $bytes.Length - $byteCount)
            $byteCount += $read
        } while ($read -gt 0 -and $byteCount -lt $bytes.Length)

        if ($byteCount -gt $byteLimit) {
            $issues.Add([pscustomobject]@{ Code = 'FileTooLarge'; Limit = $byteLimit })
            return $result
        }
    }
    catch {
        $issues.Add([pscustomobject]@{ Code = 'FileUnreadable' })
        return $result
    }
    finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }

    try {
        $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
        $csv = $utf8.GetString($bytes, 0, $byteCount)
    }
    catch [System.Text.DecoderFallbackException] {
        $issues.Add([pscustomobject]@{ Code = 'InvalidUtf8' })
        return $result
    }

    $offset = 0
    if ($csv.Length -gt 0 -and $csv[0] -eq [char]0xFEFF) {
        $offset++
    }

    $required = @('Title', 'Display Prompt', 'Prompt Text', 'Locale', 'Task Type', 'Products')
    $allowed = $required + @('Department', 'Description')
    $limits = @{ Title = 35; 'Display Prompt' = 132; 'Prompt Text' = 8000; Department = 120; Description = 200 }

    # Match exactly one field and its delimiter. Atomic groups keep long fields from
    # backtracking. Quoted fields preserve line breaks and decode doubled quotes.
    $fieldPattern = [regex]'\G(?:"(?<quoted>(?>[^"]+|"")*)"|(?<plain>(?>[^",\r\n]*)))(?<end>,|\r\n|\r|\n|\z)'
    $columns = [System.Collections.Generic.List[string]]::new()
    $row = 0
    $rowLimit = 100
    while ($offset -lt $csv.Length) {
        $row++
        if ($row -gt ($rowLimit + 1)) {
            $issues.Add([pscustomobject]@{ Code = 'TooManyRows'; Row = $row; Limit = $rowLimit })
            return $result
        }

        $values = [System.Collections.Generic.List[string]]::new()
        do {
            $columnIndex = $values.Count + 1
            if ($columnIndex -gt $allowed.Count) {
                $issues.Add([pscustomobject]@{ Code = 'TooManyColumns'; Row = $row; ColumnIndex = $columnIndex })
                return $result
            }

            $match = $fieldPattern.Match($csv, $offset)
            if (-not $match.Success) {
                $issues.Add([pscustomobject]@{ Code = 'MalformedCsv'; Row = $row; ColumnIndex = $columnIndex })
                return $result
            }

            if ($match.Groups['quoted'].Success) {
                $values.Add($match.Groups['quoted'].Value.Replace('""', '"'))
            }
            else {
                $values.Add($match.Groups['plain'].Value)
            }
            $offset += $match.Length
        } while ($match.Groups['end'].Value -eq ',')

        if ($row -eq 1) {
            for ($i = 0; $i -lt $values.Count; $i++) {
                $name = $values[$i]
                if ([array]::IndexOf($allowed, $name) -lt 0) {
                    $issues.Add([pscustomobject]@{ Code = 'UnsupportedColumn'; Row = $row; ColumnIndex = $i + 1 })
                }
                elseif ($columns.Contains($name)) {
                    $issues.Add([pscustomobject]@{ Code = 'DuplicateColumn'; Row = $row; ColumnIndex = $i + 1; Field = $name })
                }
                $columns.Add($name)
            }
            foreach ($name in $required) {
                if (-not $columns.Contains($name)) {
                    $issues.Add([pscustomobject]@{ Code = 'MissingColumn'; Row = $row; Field = $name })
                }
            }
            if ($issues.Count -gt 0) {
                return $result
            }
            continue
        }

        if ($values.Count -ne $columns.Count) {
            $issues.Add([pscustomobject]@{ Code = 'ColumnCountMismatch'; Row = $row })
            continue
        }

        for ($i = 0; $i -lt $columns.Count; $i++) {
            $name = $columns[$i]
            $value = $values[$i]
            if ($name -in $required -and [string]::IsNullOrWhiteSpace($value)) {
                $issues.Add([pscustomobject]@{ Code = 'BlankRequiredField'; Row = $row; ColumnIndex = $i + 1; Field = $name })
            }
            if ($limits.ContainsKey($name) -and $value.Length -gt $limits[$name]) {
                $issues.Add([pscustomobject]@{
                    Code = 'FieldTooLong'
                    Row = $row
                    ColumnIndex = $i + 1
                    Field = $name
                    Limit = $limits[$name]
                })
            }
        }
    }

    if ($row -eq 0) {
        $issues.Add([pscustomobject]@{ Code = 'MissingHeader'; Row = 1 })
    }
    elseif ($row -eq 1) {
        $issues.Add([pscustomobject]@{ Code = 'MissingPromptRows'; Row = 2 })
    }

    $result.IsValid = $issues.Count -eq 0
    return $result
}
