using namespace System.Management.Automation.Language

Describe 'M365Internals architecture guardrails' {
    BeforeAll {
        $approvedVerbs = (Get-Verb).Verb

        function Get-ScriptInventory ([string]$Root) {
            foreach ($file in Get-ChildItem -LiteralPath $Root -Recurse -Force -File -ErrorAction Stop) {
                if ($file.Extension -notin '.ps1', '.psm1') { continue }
                $ast = [Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
                [pscustomobject]@{
                    Path = [IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
                    Name = $file.BaseName
                    Ast = $ast
                    TopLevel = @($ast.FindAll({ $args[0] -is [FunctionDefinitionAst] }, $false))
                }
            }
        }

        function Find-PublicFunctionIssue ($File, [string[]]$Exports) {
            if ($File.TopLevel.Count -ne 1 -or $File.TopLevel[0].Name -cne $File.Name) {
                "$($File.Path) expected one matching definition, found [$($File.TopLevel.Name -join ', ')]"
            }
            elseif (@($Exports -ceq $File.Name).Count -ne 1) {
                "$($File.Path) expected one exact export"
            }
        }

        function Find-UnapprovedVerb ([ScriptBlockAst]$Ast) {
            foreach ($definition in $Ast.FindAll({ $args[0] -is [FunctionDefinitionAst] }, $true)) {
                $name = ($definition.Name -split ':')[-1]
                if ($name -notlike '*-*' -or ($name -split '-', 2)[0] -notin $approvedVerbs) {
                    '{0}:{1} {2}' -f $definition.Extent.File, $definition.Extent.StartLineNumber, $definition.Name
                }
            }
        }

        function Get-DirectHttpCall ($File) {
            foreach ($call in $File.Ast.FindAll({ $args[0] -is [CommandAst] }, $true)) {
                $command = $call.GetCommandName()
                if ($command -match '(^|[\\/])(Invoke-RestMethod|Invoke-WebRequest|irm|iwr|(curl|wget)(\.exe)?)$') {
                    "$($File.Path) $command"
                }
            }
        }

        function Get-UnwrappedExpression ([ExpressionAst]$Expression) {
            while ($Expression -is [ParenExpressionAst]) {
                $Expression = $Expression.Pipeline.GetPureExpression()
            }
            return $Expression
        }

        function Find-BooleanPropertyCast ($File) {
            $conversions = $File.Ast.FindAll({
                param($node)
                $node -is [ConvertExpressionAst] -or
                    ($node -is [BinaryExpressionAst] -and $node.Operator -eq [TokenKind]::As)
            }, $true)

            foreach ($conversion in $conversions) {
                if ($conversion -is [ConvertExpressionAst]) {
                    $target = $conversion.Type.TypeName.FullName
                    $value = $conversion.Child
                }
                else {
                    $type = Get-UnwrappedExpression $conversion.Right
                    # Inspect only literal targets. Never evaluate a computed type expression.
                    if ($type -is [TypeExpressionAst]) { $target = $type.TypeName.FullName }
                    elseif ($type -is [StringConstantExpressionAst]) { $target = $type.Value.Trim() }
                    else { continue }
                    $value = $conversion.Left
                }

                if ($target -match '^(?:System\.)?Nullable\[\s*(.+?)\s*\]$') { $target = $Matches[1] }
                if ($target -notin 'bool', 'boolean', 'System.Boolean') { continue }
                $operand = Get-UnwrappedExpression $value
                # Method calls also derive from MemberExpressionAst.
                if ($operand -is [MemberExpressionAst] -and $operand -isnot [InvokeMemberExpressionAst]) {
                    '{0}:{1} {2}' -f $File.Path, $conversion.Extent.StartLineNumber, $conversion.Extent.Text
                }
            }
        }

        $root = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '../../M365Internals')).FullName
        $scripts = @(Get-ScriptInventory $root)
        $public = @($scripts | Where-Object Path -like 'functions/*.ps1')
        if (!$public.Count) { throw 'No public command scripts found.' }
    }

    Context 'Admin setting definitions' {
        BeforeAll {
            $data = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'internal/data/AdminSettingDefinitions.psd1') -ErrorAction Stop
            $methods = 'Post', 'Put', 'Patch'
        }

        It 'has valid routes, write methods and unambiguous aliases' {
            foreach ($item in $data.Definitions.GetEnumerator()) {
                $entry = $item.Value
                ($entry.Path -is [string] -and $entry.Path -match '^/\S+$') | Should -BeTrue -Because $item.Key
                if ($entry.ContainsKey('Method')) { $entry.Method -cin $methods | Should -BeTrue -Because $item.Key }
            }
            foreach ($alias in $data.Aliases.GetEnumerator()) {
                $data.Definitions.ContainsKey($alias.Key) | Should -BeFalse -Because $alias.Key
                $data.Definitions.ContainsKey($alias.Value) | Should -BeTrue -Because $alias.Key
            }
        }

        It 'resolves public <_> selectors and every supported write' -ForEach 'Company', 'People', 'Security', 'App', 'UserOwnedApp', 'Microsoft365Group' {
            $family = $_
            foreach ($verb in 'Get', 'Set') {
                $command = "$verb-M365Admin${family}Setting"
                $parameters = $public.Where({ $_.Name -eq $command })[0].TopLevel[0].Body.ParamBlock.Parameters
                $names = if ($command -eq 'Set-M365AdminUserOwnedAppSetting') {
                    # Three Boolean parameters instead of a Name selector.
                    'StoreAccess', 'LetUsersStartTrials', 'AutoClaimPolicy'
                }
                else {
                    $attributes = $parameters.Where({ $_.Name.VariablePath.UserPath -eq 'Name' }).Attributes
                    $attributes.Where({ $_.TypeName.Name -eq 'ValidateSet' }).PositionalArguments.Value
                }
                $names | Should -Not -BeNullOrEmpty
                foreach ($name in $names) {
                    if ($verb -eq 'Get' -and $name -in 'All', 'DataLocation', 'KeyboardShortcuts', 'PersonInfoOnProfileCards',
                        'CloudAppDiscoveryUploadedStreams', 'CloudAppDiscoveryAggregatedAppsDetails') { continue }
                    $key = $data.Aliases[$name] ?? $name
                    $entry = $data.Definitions[$key]
                    $entry | Should -Not -BeNullOrEmpty -Because "$command -Name $name"
                    if ($verb -eq 'Set') { $entry.Method -cin $methods | Should -BeTrue -Because "$command $name" }
                    if ($family -eq 'Company') { $entry.Name | Should -BeExactly $key }
                }
            }
        }
    }

    It 'keeps top-level helper names unique and out of the manifest exports' {
        $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'M365Internals.psd1')
        $names = foreach ($file in $scripts | Where-Object Path -notlike 'functions/*.ps1') {
            foreach ($helper in $file.TopLevel) { ($helper.Name -split ':')[-1] }
        }
        $names | Group-Object | Where-Object Count -gt 1 | Should -BeNullOrEmpty
        $names | Where-Object { $_ -in $manifest.FunctionsToExport } | Should -BeNullOrEmpty
    }

    It 'defines one public function matching the filename and export exactly' {
        # Manifest.Tests.ps1 already checks filename membership in both directions.
        $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'M365Internals.psd1')
        $manifest.FunctionsToExport.Count | Should -Be $public.Count
        $issues = foreach ($file in $public) { Find-PublicFunctionIssue $file $manifest.FunctionsToExport }
        $issues | Should -BeNullOrEmpty
    }

    It 'uses approved verbs for public, internal and nested functions' {
        $issues = foreach ($file in $scripts) { Find-UnapprovedVerb $file.Ast }
        $issues | Should -BeNullOrEmpty
    }

    It 'limits direct public HTTP to the two branches of Invoke-M365AdminRestMethod' {
        $expected = @(
            'functions/Invoke-M365AdminRestMethod.ps1 Invoke-RestMethod'
            'functions/Invoke-M365AdminRestMethod.ps1 Invoke-RestMethod'
        )
        $actual = @(foreach ($file in $public) { Get-DirectHttpCall $file })
        Compare-Object $expected $actual -CaseSensitive | Should -BeNullOrEmpty
    }

    It 'avoids Boolean casts of public cmdlet properties' {
        $issues = foreach ($file in $public) { Find-BooleanPropertyCast $file }
        $issues | Should -BeNullOrEmpty -Because 'a nonempty string such as "false" casts to true'
    }

    Context 'Synthetic AST controls' {
        It 'reports the location of <Expression> inside a public function' -ForEach @(
            @{ Expression = '[bool]$response.Enabled' }
            @{ Expression = '[Nullable[bool]]$response.Settings.Enabled' }
            @{ Expression = '[System.Boolean](($response.Enabled))' }
            @{ Expression = '[nullable[bool]]($response.Enabled)' }
            @{ Expression = '$response.Enabled -as [bool]' }
            @{ Expression = '($response.Enabled) -as [boolean]' }
            @{ Expression = '(($response.Enabled)) -as ([System.Nullable[System.Boolean]])' }
            @{ Expression = '$response.Enabled -as ''bool''' }
            @{ Expression = '($response.Enabled) -as ''System.Boolean''' }
            @{ Expression = '$response.Enabled -as ''Nullable[bool]''' }
            @{ Expression = '$response.Enabled -as "Boolean"' }
        ) {
            $source = "function Get-Example {`n    $Expression`n}"
            $parseErrors = $null
            $ast = [Parser]::ParseInput($source, [ref]$null, [ref]$parseErrors)
            $parseErrors | Should -BeNullOrEmpty
            Find-BooleanPropertyCast @{ Ast = $ast; Path = 'example.ps1' } | Should -BeExactly "example.ps1:2 $Expression"
        }

        It 'allows typed parameters, flags, type tests and comparisons' {
            $source = @'
function Get-Example {
    param([bool]$Enabled, [nullable[bool]]$Override, [switch]$Force)
    # [bool]$response.Enabled
    '$response.Enabled -as [bool]'
    $guardConnection = [bool]$ExpectedConnection
    [bool]$Force
    $Override -as [bool]
    $response.Enabled -is [bool]
    $response.Enabled -isnot [nullable[bool]]
    [bool]($response.Enabled -eq 'true')
    [bool]$response.ContainsKey('Enabled')
    ($response.Enabled.Equals('true')) -as 'bool'
    $response.Enabled -as [string]
    $response.Enabled -as 'Nullable[int]'
    $response.Enabled -as $targetType
    $response.Enabled -as "System.$typeName"
    [string]$response.Enabled
}
'@
            $parseErrors = $null
            $ast = [Parser]::ParseInput($source, [ref]$null, [ref]$parseErrors)
            $parseErrors | Should -BeNullOrEmpty
            Find-BooleanPropertyCast @{ Ast = $ast; Path = 'example.ps1' } | Should -BeNullOrEmpty
        }

        It 'counts top-level helpers recursively and checks nested verbs separately' {
            $folder = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'internal/functions/deep')
            Set-Content -LiteralPath (Join-Path $folder.FullName 'Get-Example.ps1') -Value @'
function Get-Example {
    function script:Bogus-Verb {}
}
function Get-Extra {}
'@
            $sample = Get-ScriptInventory $TestDrive
            $sample.Path | Should -BeExactly 'internal/functions/deep/Get-Example.ps1'
            $sample.TopLevel.Name | Should -Be @('Get-Example', 'Get-Extra')
            Find-UnapprovedVerb $sample.Ast | Should -BeLike '*script:Bogus-Verb'
            Find-PublicFunctionIssue $sample 'Get-Example' | Should -Not -BeNullOrEmpty
        }

        It 'rejects case drift in the <Part>' -ForEach @(
            @{ Part = 'definition'; Definition = 'Get-example'; Export = 'Get-Example' }
            @{ Part = 'export'; Definition = 'Get-Example'; Export = 'Get-example' }
        ) {
            $folder = New-Item -ItemType Directory -Path (Join-Path $TestDrive $Part)
            Set-Content -LiteralPath (Join-Path $folder.FullName 'Get-Example.ps1') -Value "function $Definition {}"
            Find-PublicFunctionIssue (Get-ScriptInventory $folder.FullName) $Export | Should -BeLike "*$Part*"
        }

        It 'counts repeated calls and nested aliases while ignoring comments, strings and wrappers' {
            $source = @'
function Get-Example {
    # Invoke-WebRequest
    'Invoke-RestMethod'
    Invoke-M365AdminRestMethod
    & 'irm'
    Microsoft.PowerShell.Utility\iwr
    Invoke-WebRequest
    Invoke-RestMethod
    Invoke-RestMethod
}
'@
            $ast = [Parser]::ParseInput($source, [ref]$null, [ref]$null)
            Get-DirectHttpCall @{ Ast = $ast; Path = 'example.ps1' } | Should -Be @(
                'example.ps1 irm'
                'example.ps1 Microsoft.PowerShell.Utility\iwr'
                'example.ps1 Invoke-WebRequest'
                'example.ps1 Invoke-RestMethod'
                'example.ps1 Invoke-RestMethod'
            )
        }
    }
}
