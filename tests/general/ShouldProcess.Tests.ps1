using namespace System.Management.Automation.Language

Describe 'Public CRUD mutators' {
    BeforeDiscovery {
        $moduleRoot = Join-Path $PSScriptRoot '../../M365Internals'
        $manifest = Import-PowerShellDataFile (Join-Path $moduleRoot 'M365Internals.psd1')
        # Invoke-M365AdminRestMethod is a general transport supporting reads and writes.
        $mutators = foreach ($name in $manifest.FunctionsToExport) {
            if ($name -match '^(Add|New|Set|Update|Remove|Clear|Enable|Disable|Reset|Rename)-') {
                @{ Name = $name; Path = Join-Path $moduleRoot "functions/$name.ps1" }
            }
        }
        if (-not $mutators) { throw 'No public CRUD mutators found in FunctionsToExport.' }
    }

    It '<Name> enables SupportsShouldProcess and calls $PSCmdlet.ShouldProcess' -ForEach $mutators {
        $parseErrors = $null
        $ast = [Parser]::ParseFile($Path, [ref]$null, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty
        $functions = @($ast.EndBlock.Statements | Where-Object {
            $_ -is [FunctionDefinitionAst] -and $_.Name -eq $Name
        })
        $functions.Count | Should -Be 1
        $body = $functions[0].Body

        $binding = $body.ParamBlock.Attributes | Where-Object {
            $_.TypeName.Name -in 'CmdletBinding', 'CmdletBindingAttribute'
        }
        $support = $binding.NamedArguments | Where-Object {
            $_.ArgumentName -eq 'SupportsShouldProcess' -and
            ($_.ExpressionOmitted -or ($_.Argument -is [VariableExpressionAst] -and
                $_.Argument.VariablePath.UserPath -eq 'true'))
        }
        $support | Should -Not -BeNullOrEmpty -Because "$Name must enable SupportsShouldProcess"

        # A call in a nested helper does not establish that the public command uses its own PSCmdlet.
        $call = $body.Find({
            param($node)
            $node -is [InvokeMemberExpressionAst] -and -not $node.Static -and
                $node.Expression -is [VariableExpressionAst] -and
                $node.Expression.VariablePath.UserPath -eq 'PSCmdlet' -and
                $node.Member -is [StringConstantExpressionAst] -and
                $node.Member.Value -eq 'ShouldProcess' -and $node.Arguments.Count -gt 0
        }, $false)
        $call | Should -Not -BeNullOrEmpty -Because "$Name must call `$PSCmdlet.ShouldProcess(...)"
    }

    It '<Name> uses explicit WhatIf in help and packaged guide examples' -ForEach $mutators {
        $ast = [Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $guide = Join-Path (Split-Path (Split-Path $Path)) 'README.md'
        $examples = $ast.EndBlock.Statements[0].GetHelpContent().Examples
        $guideExamples = Get-Content -LiteralPath $guide | Where-Object { $_ -match "^\s*$Name\b" }
        $guideExamples | Should -Not -BeNullOrEmpty
        foreach ($example in (@($examples) + @($guideExamples))) {
            $code = ($example -split '\r?\n\s*\r?\n', 2)[0]
            $commands = [Parser]::ParseInput($code, [ref]$null, [ref]$null).FindAll({
                param($node)
                $node -is [CommandAst] -and $node.GetCommandName() -eq $Name
            }, $true)
            $commands | Should -Not -BeNullOrEmpty
            foreach ($command in $commands) {
                $command.CommandElements | Where-Object {
                    $_ -is [CommandParameterAst] -and $_.ParameterName -eq 'WhatIf' -and $null -eq $_.Argument
                } | Should -Not -BeNullOrEmpty -Because "the example should only preview changes in $code"
            }
        }
    }
}
