$ErrorActionPreference = 'Stop'
foreach ($fixture in ($env:M365RAY_FIXTURES | ConvertFrom-Json)) {
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($fixture.script, [ref]$null, [ref]$errors)
    $statements = $ast.EndBlock.Statements
    $commands = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
    if ($errors.Count -or $statements.Count -ne 2 -or $commands.Count -ne 1 -or
        $commands[0].GetCommandName() -cne 'Invoke-M365AdminRestMethod' -or
        $statements[0].Left.VariablePath.UserPath -cne 'Body') {
        throw "Unexpected fallback script structure: $($fixture.script)"
    }
    $literal = $statements[0].Right.Expression
    if ($literal -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or
        $literal.StringConstantType -ne 'SingleQuoted' -or
        -not [string]::Equals($literal.Value, $fixture.expected, [StringComparison]::Ordinal)) {
        throw "Body did not round-trip as a single inert string: $($fixture.script)"
    }
}
