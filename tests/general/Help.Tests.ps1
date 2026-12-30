BeforeDiscovery {
    $root = Join-Path $PSScriptRoot '../../M365Internals'
    $definitions = foreach ($folder in 'functions', 'internal/functions') {
        foreach ($file in Get-ChildItem (Join-Path $root $folder) -Recurse -File -Filter '*.ps1' -ErrorAction Stop) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            foreach ($definition in $ast.EndBlock.Statements) {
                if ($definition -isnot [System.Management.Automation.Language.FunctionDefinitionAst] -or $definition.IsFilter) { continue }
                @{ Name = $definition.Name; Help = $definition.GetHelpContent(); Public = $folder -eq 'functions' }
            }
        }
    }
    if (!$definitions) { throw 'No functions found for help checks.' }
}

Describe 'Comment-based help' {
    It '<Name> documents the function and its parameters' -ForEach $definitions {
        $Help | Should -Not -BeNullOrEmpty
        $command = & (Get-Module M365Internals) {
            param($FunctionName)
            Get-Command -Name $FunctionName -CommandType Function -ErrorAction Stop
        } $Name
        $command.ModuleName | Should -BeExactly 'M365Internals'
        $issues = @(
            foreach ($field in 'Synopsis', 'Description', 'Examples') {
                if ([string]::IsNullOrWhiteSpace(($Help.$field -join ''))) { "Missing $field" }
            }
            foreach ($parameter in $command.Parameters.Keys) {
                if ($parameter -in [System.Management.Automation.PSCmdlet]::CommonParameters) { continue }
                if ([string]::IsNullOrWhiteSpace($Help.Parameters[$parameter.ToUpperInvariant()])) {
                    "Missing description for -$parameter"
                }
            }
            foreach ($parameter in $Help.Parameters.Keys) {
                if (!$command.Parameters.ContainsKey($parameter)) { "Unknown parameter -$parameter" }
            }
        )
        $issues | Should -BeNullOrEmpty
        if ($Public) {
            $rendered = Get-Help "M365Internals\$Name" -ErrorAction Stop
            $rendered.Description | Should -Not -BeNullOrEmpty
            $rendered.Examples.Example[0].Code | Should -Not -BeNullOrEmpty
        }
    }
}
