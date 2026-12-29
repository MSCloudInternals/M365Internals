using namespace System.Management.Automation.Language

param(
    [Parameter()]
    [string]$RepositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path,

    [Parameter()]
    [string]$SpecRoot,

    [Parameter()]
    [string]$OutputDirectory = (Join-Path (Join-Path $RepositoryRoot 'TestResults') 'Artifacts'),

    [Parameter()]
    [switch]$PassThru
)

Set-StrictMode -Version 1.0

function Get-M365AdminSpecOperations {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$SpecRoot
    )

    if (-not (Test-Path -LiteralPath $SpecRoot)) {
        throw "Spec root '$SpecRoot' does not exist."
    }

    # The nodoc bundle uses two spaces per level. Bound each operation before
    # looking for descriptions so siblings and trailing components cannot leak in.
    $files = Get-ChildItem -LiteralPath $SpecRoot -Filter *.yml -File |
        Where-Object Name -notin @('openapi.yml', 'common.yml') | Sort-Object Name
    $operations = foreach ($file in $files) {
        $yaml = (Get-Content -LiteralPath $file.FullName -Raw) -replace '\r\n', "`n"
        foreach ($path in [regex]::Matches($yaml, '(?ms)^  (/[^\n]+): *\n(.*?)(?=^ {0,2}\S|\z)')) {
            $template = $path.Groups[1].Value
            foreach ($operation in [regex]::Matches($path.Groups[2].Value, '(?ms)^    (get|post|put|patch|delete): *\n(.*?)(?=^    \S|\z)')) {
                $method = [cultureinfo]::InvariantCulture.TextInfo.ToTitleCase($operation.Groups[1].Value)
                $block = $operation.Groups[2].Value
                $id = [regex]::Match($block, '(?m)^      operationId: *([^\n]+)').Groups[1].Value.Trim(' ', '"', "'")
                $canonical = [regex]::Match($block, '(?m)^        canonicalPath: *["'']?(/[^\s"'']+)').Groups[1].Value
                $tags = [regex]::Match($block, '(?m)^      tags: *(?:\[([^\n]*)\]|((?:\n        - [^\n]+)+))')
                $safety = [regex]::Match($block, '(?m)^      x-nodoc-operation-safety:\n        class: *([\w-]+)').Groups[1].Value
                $action = ($id -split '\.')[-1]

                # Intent for triage only. A batch can include arbitrary operations.
                $kind = if ($safety -in 'mutation', 'write' -or $method -in 'Put', 'Patch', 'Delete') {
                    'Mutation'
                }
                elseif ($template -match '/\$batch$' -or ($safety -and $safety -ne 'read-only')) {
                    'Unknown'
                }
                elseif ($action -cmatch '^(Set|Update|Save|Create|Delete|Remove|Add|Start|Enable|Disable)(?=[A-Z_]|$)' -or
                    $action -in 'SACProvisioning', 'BlockGenAIRecommendationView') {
                    'Mutation'
                }
                elseif ($method -eq 'Get') { 'Read' }
                elseif ($safety -eq 'read-only' -or $action -cmatch '^(Get|List|Fetch|Check|Search|Query|Retrieve)(?=[A-Z_]|$)') { 'ReadPost' }
                else { 'Unknown' }

                $success = [regex]::Match($block, '(?ms)^        [''"]?2\d\d[''"]?: *\n(.*?)(?=^ {0,8}\S|\z)').Groups[1].Value
                [pscustomobject]@{
                    File = $file.Name
                    PathTemplate = $template
                    EffectivePathTemplate = if ($canonical) { $canonical } else { $template }
                    Method = $method
                    OperationId = $id
                    Tags = @(( $tags.Groups[1].Value + $tags.Groups[2].Value ) -split ',|\n        - ' |
                        ForEach-Object { $_.Trim(' ', '"', "'") } | Where-Object { $_ })
                    CanonicalPath = if ($canonical) { $canonical }
                    OperationKind = $kind
                    PendingSchema = $block -match '(?m)\bschema pending\b|\bpending schema\b|^ +description:\s*(?:[>|][-+]?\s*)?["'']?pending\b'
                    HasResponseSchema = $block -notmatch 'schema remains unknown' -and $success -match '(?m)^ +(?:\$ref: .*#/components/schemas/|properties: *$|type: (?:string|number|integer|boolean)\b)'
                }
            }
        }
    }

    $operations | Sort-Object File, EffectivePathTemplate, Method, OperationId
}

function Get-M365AdminSpecCoverageCmdletInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RepositoryRoot,
        [hashtable]$CommandAsts = @{}
    )

    # Inspect the manifest and matching function definitions without loading the module.
    $module = Join-Path $RepositoryRoot 'M365Internals'
    $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $module 'M365Internals.psd1')
    $errors = $null
    foreach ($name in ($manifest.FunctionsToExport | Sort-Object -Unique)) {
        $file = Join-Path $module "functions/$name.ps1"
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $ast = [Parser]::ParseFile($file, [ref]$null, [ref]$errors)
        if ($errors) { throw "Cannot inspect $file. $($errors[0].Message)" }
        $definition = $ast.Find({ param($node)
            $node -is [FunctionDefinitionAst] -and $node.Name -eq $name
        }, $false)
        if (-not $definition) { continue }
        $CommandAsts[$name] = $definition.Body
        $parameters = $definition.Body.ParamBlock.Parameters
        $nameValues = foreach ($parameter in $parameters) {
            if ($parameter.Name.VariablePath.UserPath -ne 'Name') { continue }
            foreach ($attribute in $parameter.Attributes) {
                if ($attribute.TypeName.Name -eq 'ValidateSet') { $attribute.PositionalArguments.Value }
            }
        }

        [pscustomobject]@{
            Cmdlet = $name
            Verb = ($name -split '-', 2)[0]
            NameValues = @($nameValues | Sort-Object -Unique)
            HasForce = $parameters.Name.VariablePath.UserPath -contains 'Force'
            HasRaw = $parameters.Name.VariablePath.UserPath -contains 'Raw'
            HasRawJson = $parameters.Name.VariablePath.UserPath -contains 'RawJson'
        }
    }
}

function Get-M365AdminSpecCoverageRegistryOperations {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RepositoryRoot
    )

    . (Join-Path (Join-Path $RepositoryRoot 'build') 'PortalSurfaceRegistry.ps1')
    $registry = Import-PortalSurfaceRegistry -RepositoryRoot $RepositoryRoot

    $operations = [System.Collections.Generic.List[object]]::new()

    if ($registry.PSObject.Properties.Name -contains 'CmdletOperations') {
        foreach ($operation in @($registry.CmdletOperations)) {
            $operations.Add([pscustomobject]@{
                Source = 'CmdletOperation'
                PlanId = ''
                GroupName = 'CmdletOperations'
                RequestName = [string]$operation.Cmdlet
                Method = [string]$operation.Method
                PathTemplate = [string]$operation.PathTemplate
            }) | Out-Null
        }
    }

    foreach ($plan in @($registry.PlaywrightPlans)) {
        foreach ($group in @($plan.Groups)) {
            foreach ($request in @($group.Requests)) {
                $operations.Add([pscustomobject]@{
                    Source = 'PlaywrightPlan'
                    PlanId = [string]$plan.Id
                    GroupName = [string]$group.Name
                    RequestName = [string]$request.Name
                    Method = if ($request.PSObject.Properties.Name -contains 'Method') { [string]$request.Method } else { 'Get' }
                    PathTemplate = [string]$request.PathTemplate
                }) | Out-Null
            }
        }
    }

    foreach ($surface in @($registry.InteractiveSurfaces)) {
        if (-not ($surface.PSObject.Properties.Name -contains 'PathTemplate')) {
            continue
        }

        $operations.Add([pscustomobject]@{
            Source = 'InteractiveSurface'
            PlanId = 'interactive'
            GroupName = 'InteractiveSurfaces'
            RequestName = [string]$surface.Name
            Method = if ($surface.PSObject.Properties.Name -contains 'Method') { [string]$surface.Method } else { 'Get' }
            PathTemplate = [string]$surface.PathTemplate
        }) | Out-Null
    }

    if ($registry.PSObject.Properties.Name -contains 'WriteProbePlans') {
        foreach ($plan in @($registry.WriteProbePlans)) {
            foreach ($request in @($plan.Requests)) {
                $methods = if ($request.PSObject.Properties.Name -contains 'Methods') {
                    @($request.Methods)
                }
                elseif ($request.PSObject.Properties.Name -contains 'Method') {
                    @($request.Method)
                }
                else {
                    @()
                }

                foreach ($method in $methods) {
                    $operations.Add([pscustomobject]@{
                        Source = 'WriteProbePlan'
                        PlanId = [string]$plan.Id
                        GroupName = [string]$request.Name
                        RequestName = [string]$request.Name
                        Method = [string]$method
                        PathTemplate = [string]$request.PathTemplate
                    }) | Out-Null
                }
            }
        }
    }

    return @($operations.ToArray() | Sort-Object PathTemplate, Method, RequestName)
}

function Get-M365AdminSpecCoverageRoutes {
    param($RepositoryRoot, $CommandAsts, $CmdletInventory)

    $inventory = @{}
    foreach ($entry in $CmdletInventory) { $inventory[$entry.Cmdlet] = $entry }
    $mappingFile = Join-Path $RepositoryRoot 'M365Ray/CmdletApiMapping.json'
    if (Test-Path -LiteralPath $mappingFile) {
        foreach ($mapping in (Get-Content -LiteralPath $mappingFile -Raw | ConvertFrom-Json)) {
            if ($mapping.ApiUri -notmatch '^https://admin\.cloud\.microsoft(/.*)$') { continue }
            $route = $Matches[1]
            $command = $inventory[$mapping.Cmdlet]
            $method = if ($mapping.Method) { $mapping.Method } elseif ($command.Verb -eq 'Get') { 'Get' }
            $validName = $mapping.Parameters.Name -notlike 'fixed:*' -or
                $mapping.Parameters.Name.Substring(6) -in $command.NameValues
            [pscustomobject]@{
                Source = 'CmdletApiMapping'
                PathTemplate = $route
                Method = $method
                # A body-specific batch reader cannot implement arbitrary batches.
                RequestName = if ($command -and $validName -and !$mapping.MatchBodyIncludes) { $command.Cmdlet }
            }
        }
    }

    # Internal files can contain several helpers. Index definitions by name.
    $internal = Join-Path $RepositoryRoot 'M365Internals/internal/functions'
    foreach ($file in (Get-ChildItem -LiteralPath $internal -Filter '*.ps1' -Recurse -File)) {
        $errors = $null
        $tree = [Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
        if ($errors) { throw "Cannot inspect $file. $($errors[0].Message)" }
        foreach ($definition in $tree.FindAll({ $args[0] -is [FunctionDefinitionAst] }, $false)) {
            if (!$inventory.ContainsKey($definition.Name)) { $CommandAsts[$definition.Name] = $definition.Body }
        }
    }
    $appPaths = @{}
    $resolver = $CommandAsts['Get-M365AdminAppSettingPath']
    if ($resolver) {
        $switch = $resolver.Find({ $args[0] -is [SwitchStatementAst] }, $true)
        foreach ($clause in $switch.Clauses) {
            # Includes shared labels such as { $_ -in 'Store', 'StoreAccess' }.
            foreach ($label in $clause.Item1.FindAll({ $args[0] -is [StringConstantExpressionAst] }, $true)) {
                $appPaths[$label.Value] = $clause.Item2.Statements[0].GetPureExpression().Value
            }
        }
    }

    $isRoute = {
        ($args[0] -is [StringConstantExpressionAst] -or $args[0] -is [ExpandableStringExpressionAst]) -and
            $args[0].Value -like '/*'
    }
    $settingsWriteMethods = 'Post', 'Put', 'Patch'
    # Read the shared setting definitions without importing or executing the module.
    $settingDefinitions = @{}
    $resolver = $CommandAsts['Get-M365AdminSettingDefinition']
    if ($resolver) {
        $switch = $resolver.Find({ $args[0] -is [SwitchStatementAst] }, $false)
        foreach ($clause in $switch.Clauses) {
            if ($clause.Item2.Statements.Count -ne 1 -or
                $clause.Item2.Statements[0] -isnot [PipelineAst]) { continue }
            $entry = $clause.Item2.Statements[0].GetPureExpression()
            if ($entry -isnot [HashtableAst]) { continue }
            $fields = @{}
            foreach ($pair in $entry.KeyValuePairs) {
                $fields[$pair.Item1.Value] = $pair.Item2.GetPureExpression()
            }
            $path = $fields.Path
            if ($path -is [BinaryExpressionAst] -and $path.Operator -eq 'Format' -and
                $path.Right.Extent.Text -eq '$TenantId') { $path = $path.Left }
            if ($path -isnot [StringConstantExpressionAst] -or $path.Value -notlike '/*') { continue }
            if ($clause.Item1 -isnot [StringConstantExpressionAst] -and
                $clause.Item1.Extent.Text -notmatch '^\{\s*\$_ -in ''\w+''(?:, ''\w+'')+\s*\}$') { continue }
            foreach ($label in $clause.Item1.FindAll({ $args[0] -is [StringConstantExpressionAst] }, $true)) {
                $settingDefinitions[$label.Value] = @{ Path = $path.Value; Method = $fields.Method.Value }
            }
        }
    }
    # Settings paths are literal values or format templates. A literal embedded
    # in a command or concatenation does not establish the resulting route.
    $isSettingRoute = {
        $literal = $args[0]
        if ($literal -isnot [StringConstantExpressionAst] -or $literal.Value -notlike '/*') { return $false }
        $expression = $literal
        if ($literal.Parent.Operator -eq 'Format' -and $literal.Parent.Left -eq $literal) {
            $expression = $literal.Parent
        }
        $expression.Parent -is [CommandExpressionAst]
    }
    foreach ($name in $CommandAsts.Keys) {
        if ($name -notlike '*-M365Admin*') { continue }
        $ast = $CommandAsts[$name]
        $file = [IO.Path]::GetRelativePath($RepositoryRoot, $ast.Extent.File)
        foreach ($literal in $ast.FindAll($isRoute, $true)) {
            [pscustomobject]@{ Source = 'Code'; PathTemplate = $literal.Value; File = $file }
        }

        if (!$inventory.ContainsKey($name)) { continue }
        $assignments = $ast.FindAll({
            $args[0] -is [AssignmentStatementAst] -and $args[0].Left -is [VariableExpressionAst] -and $args[0].Operator -eq 'Equals'
        }, $true)
        $variables = @{}
        :request foreach ($call in $ast.FindAll({
            $args[0] -is [CommandAst] -and $args[0].GetCommandName() -in 'Get-M365AdminPortalData',
                'Invoke-M365AdminRestMethod', 'Invoke-M365PortalRequest', 'Get-SearchPortalData',
                'Get-BillingUsageSharedPayload', 'Get-M365AdminPlatformMetadataResult',
                'Get-M365AdminSettingSection', 'Invoke-M365AdminSettingsWrite'
        }, $true)) {
            $arguments = @{}
            $elements = $call.CommandElements
            $section = $call.GetCommandName() -eq 'Get-M365AdminSettingSection'
            $write = $call.GetCommandName() -eq 'Invoke-M365AdminSettingsWrite'
            $settingsCall = $section -or $write
            # Settings calls can place a literal options splat after -Path.
            $splats = if ($settingsCall) { $elements.Where({ $_.Splatted }) }
            elseif ($elements[1].Splatted) { $elements[1] }
            foreach ($element in $splats) {
                $variable = $element.VariablePath.UserPath
                $splat = $assignments.Where({ $_.Left.VariablePath.UserPath -eq $variable })
                if ($splat.Count -ne 1 -or $splat[0].Right.Expression -isnot [HashtableAst]) { continue request }
                foreach ($pair in $splat[0].Right.Expression.KeyValuePairs) {
                    if ($pair.Item1.Value -in 'Path', 'Endpoint', 'Method') {
                        $arguments[$pair.Item1.Value] = $pair.Item2.GetPureExpression()
                    }
                }
                if ($call.GetCommandName() -eq 'Get-M365AdminPlatformMetadataResult') {
                    $arguments.Path = $arguments.Endpoint
                }
            }
            for ($i = 1; $i -lt $elements.Count - 1; $i++) {
                if ($elements[$i].ParameterName -in 'Path', 'Method') {
                    $arguments[$elements[$i].ParameterName] = $elements[$i + 1]
                }
            }
            # A section read cannot bind an explicit Method, even Get.
            if ($arguments.ContainsKey('Method') -and ($section -or !$arguments.Method)) { continue }
            if ($settingsCall -and $elements[-1].ParameterName -eq 'Method') { continue }
            $method = if (!$arguments.Method) { 'Get' } else { $arguments.Method.Extent.Text.Trim('"', "'") }
            $path = $arguments.Path
            if ($settingDefinitions.Count -and $path.Extent.Text -match '^\$(\w+)\.Path$') {
                $definitionVariable = $Matches[1]
                if (($write -and $method -ne ('${0}.Method' -f $definitionVariable)) -or
                    (!$write -and $method -ne 'Get')) { continue }
                $definition = $assignments.Where({ $_.Left.VariablePath.UserPath -eq $definitionVariable })
                if ($definition.Count -ne 1 -or $definition[0].Extent.EndOffset -ge $call.Extent.StartOffset -or
                    $definition[0].Right.Extent.Text -notmatch '^Get-M365AdminSettingDefinition -Name (\$Name|\w+)(?: -TenantId \$[\w.]+)?$') { continue }
                $selector = $Matches[1]
                $nameValues = $inventory[$name].NameValues
                $settings = if ($selector -eq '$Name') { $nameValues } elseif ($selector -in $nameValues) { $selector }
                foreach ($setting in $settings) {
                    $entry = $settingDefinitions[$setting]
                    if (!$entry -or ($write -and $entry.Method -notin $settingsWriteMethods)) { continue }
                    $requestMethod = if ($write) { $entry.Method } else { 'Get' }
                    [pscustomobject]@{ Source = 'Request'; PathTemplate = $entry.Path; Method = $requestMethod; RequestName = $name }
                }
                continue
            }
            if ($write -and $method -notin $settingsWriteMethods -and $arguments.Method -isnot [VariableExpressionAst]) { continue }
            if ($path -is [ParenExpressionAst]) {
                $expression = $path.Pipeline.GetPureExpression()
                if ($expression.Operator -eq 'Format') { $path = $expression.Left }
            }
            if ($settingsCall -and $path -isnot [VariableExpressionAst] -and $path -isnot [StringConstantExpressionAst]) { continue }
            if ($path -is [IndexExpressionAst]) { $path = $path.Target }
            if ($path -is [VariableExpressionAst]) {
                $variables[$path.VariablePath.UserPath] += @([pscustomobject]@{
                    Method = $method
                    Offset = $call.Extent.StartOffset
                    Settings = $settingsCall
                })
            }
            elseif ($path.Value -like '/*' -and $method -match '^(Get|Post|Put|Patch|Delete)$') {
                [pscustomobject]@{ Source = 'Request'; PathTemplate = $path.Value; Method = $method; RequestName = $name }
            }
        }

        foreach ($assignment in $assignments) {
            $uses = $variables[$assignment.Left.VariablePath.UserPath]
            if (!$uses) { continue }
            # When one variable carries both GET and POST, require a unique
            # method inside this assignment's branch (e.g. user settings).
            if (@($uses.Method | Sort-Object -Unique).Count -gt 1) {
                $uses = $uses.Where({ $_.Offset -gt $assignment.Extent.EndOffset -and $_.Offset -lt $assignment.Parent.Extent.EndOffset })
            }
            $methods = @($uses.Method | Sort-Object -Unique)
            if ($methods.Count -ne 1) { continue }
            $method = $methods[0]
            $rhs = $assignment.Right
            $settingsCall = $uses.Settings -contains $true
            $routeFilter = if ($settingsCall) { $isSettingRoute } else { $isRoute }
            if ($rhs.Extent.Text -match '^Get-M365AdminAppSettingPath\s+-Name\s+(\S+)$') {
                $argument = $Matches[1]
                $settings = if ($argument.StartsWith('$')) { $inventory[$name].NameValues } else { $argument }
                foreach ($setting in $settings) {
                    if ($appPaths[$setting] -and $method -match '^(Get|Post|Put|Patch|Delete)$') {
                        [pscustomobject]@{ Source = 'AppSettingPath'; PathTemplate = $appPaths[$setting]; Method = $method; RequestName = $name; Setting = $setting }
                    }
                }
                continue
            }
            if ($method.StartsWith('$')) {
                # Support the setters' literal if ($Name -in @(...)) method selector only.
                $selector = $assignments.Where({ $_.Left.Extent.Text -eq $method })
                if ($selector.Count -ne 1 -or $rhs -isnot [SwitchStatementAst]) { continue }
                $choice = $selector[0].Right
                if ($choice -isnot [IfStatementAst] -or $choice.Clauses.Count -ne 1 -or
                    $choice.Clauses[0].Item1.Extent.Text -notmatch '^\$Name\s+-in\s+@\(([^)]+)\)$') { continue }
                if (!$choice.ElseClause) { continue }
                $special = ($Matches[1] -replace "[' ]", '') -split ','
                $yes = $choice.Clauses[0].Item2.Statements[0].GetPureExpression().Value
                $no = $choice.ElseClause.Statements[0].GetPureExpression().Value
                foreach ($clause in $rhs.Clauses) {
                    $setting = $clause.Item1.Value
                    if ($setting -notin $inventory[$name].NameValues) { continue }
                    $selected = if ($setting -in $special) { $yes } else { $no }
                    if ($settingsCall -and $selected -notin $settingsWriteMethods) { continue }
                    foreach ($literal in $clause.Item2.FindAll($routeFilter, $true)) {
                        [pscustomobject]@{ Source = 'Request'; PathTemplate = $literal.Value; Method = $selected; RequestName = $name }
                    }
                }
                continue
            }
            if ($method -notmatch '^(Get|Post|Put|Patch|Delete)$') { continue }
            if ($rhs -is [CommandExpressionAst] -and $rhs.Expression -is [IndexExpressionAst]) {
                if ($settingsCall) { continue }
                $table = $rhs.Expression.Target.Extent.Text
                $rhs = $assignments.Where({ $_.Left.Extent.Text -eq $table }).Right
            }
            foreach ($value in $rhs) {
                foreach ($literal in $value.FindAll($routeFilter, $true)) {
                    [pscustomobject]@{ Source = 'Request'; PathTemplate = $literal.Value; Method = $method; RequestName = $name }
                }
            }
        }
    }
}

function Compare-M365AdminSpecCoverage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RepositoryRoot,

        [Parameter(Mandatory)]
        [string]$SpecRoot,

        [Parameter()]
        [string]$OutputDirectory
    )

    $resolvedRepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
    $resolvedSpecRoot = (Resolve-Path -LiteralPath $SpecRoot).Path
    $resolvedOutputDirectory = if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
        Join-Path (Join-Path $resolvedRepositoryRoot 'TestResults') 'Artifacts'
    }
    else {
        $OutputDirectory
    }

    $specOperations = @(Get-M365AdminSpecOperations -SpecRoot $resolvedSpecRoot)
    $registryOperations = @(Get-M365AdminSpecCoverageRegistryOperations -RepositoryRoot $resolvedRepositoryRoot)
    $commandAsts = @{}
    $cmdletInventory = @(Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $resolvedRepositoryRoot -CommandAsts $commandAsts)
    $routes = @(Get-M365AdminSpecCoverageRoutes $resolvedRepositoryRoot $commandAsts $cmdletInventory)
    # Compare whole paths, ignoring query values and placeholder spelling. Keep
    # registry provenance separate from inferred calls and bare code references.
    $byPath = @{}
    foreach ($route in $registryOperations + $routes) {
        $key = ($route.PathTemplate -split '\?', 2)[0] -replace '\{[\w-]+\}', '{}'
        $byPath[$key] += @($route)
    }

    $detailArray = @(foreach ($specOperation in $specOperations) {
        $method = $specOperation.Method
        $target = $specOperation.EffectivePathTemplate
        $alias = if ($target -ne $specOperation.PathTemplate) { 'CanonicalPath' }
        # MicrosoftLoop is a public setting name resolving to looppolicy. It
        # is not a literal request to MicrosoftLoop or a nodoc canonicalPath.
        if (!$alias -and $target -eq '/admin/api/settings/apps/MicrosoftLoop') {
            $setting = $routes.Where({ $_.Setting -eq 'MicrosoftLoop' }, 'First')
            if ($setting.Count) {
                $target = $setting[0].PathTemplate
                $alias = 'SettingName'
            }
        }

        $key = ($target -split '\?', 2)[0] -replace '\{[\w-]+\}', '{}'
        $evidence = @($byPath[$key] | Where-Object { $_ })
        $registry = $evidence.Where({ $_.Source -in 'CmdletOperation', 'PlaywrightPlan', 'InteractiveSurface', 'WriteProbePlan' })
        $exact = $registry.Where({ $_.Method -eq $method })
        $codeMatches = @($evidence.Where({ $_.Source -eq 'Code' }).File | Sort-Object -Unique)
        $requests = $evidence.Where({ $_.Method -eq $method -and $_.Source -in 'Request', 'AppSettingPath' })
        $mappings = $evidence.Where({
            $_.Method -eq $method -and $_.Source -in 'CmdletOperation', 'CmdletApiMapping', 'AppSettingPath', 'Request' -and
                [bool]$_.RequestName -and $_.RequestName -in $requests.RequestName
        })
        $coverageStatus = if ($alias -and $requests.Count) { 'Alias' }
        elseif ($requests.Count) { 'Implemented' }
        elseif ($exact.Source -contains 'WriteProbePlan') { 'ProposedWriteOnly' }
        elseif ($evidence.Where({ $_.Method -eq $method }).Count) { 'RouteReferenceOnly' }
        elseif ($evidence.Where({ $_.Method }).Count) { 'MethodDrift' }
        elseif ($codeMatches.Count) { 'RouteReferenceOnly' }
        else { 'MissingFromRegistryAndCode' }

        [pscustomobject]@{
            File = $specOperation.File
            Method = $method
            PathTemplate = $specOperation.PathTemplate
            EffectivePathTemplate = $specOperation.EffectivePathTemplate
            CanonicalPath = $specOperation.CanonicalPath
            OperationId = $specOperation.OperationId
            Tags = @($specOperation.Tags)
            PendingSchema = $specOperation.PendingSchema
            HasResponseSchema = $specOperation.HasResponseSchema
            OperationKind = $specOperation.OperationKind
            CoverageStatus = $coverageStatus
            AliasSource = $alias
            MatchedPathTemplate = $target
            MappedCmdlets = @($requests.RequestName | Sort-Object -Unique)
            MappingSources = @($mappings | ForEach-Object { "$($_.Source):$($_.RequestName)" } | Sort-Object -Unique)
            RegistrySources = @($exact | ForEach-Object { '{0}:{1}:{2}' -f $_.Source, $_.RequestName, $_.Method } | Sort-Object -Unique)
            RegistryPathMethods = @($registry.Method | Sort-Object -Unique)
            CodeFiles = $codeMatches
        }
    })

    # Only concrete, documented reads qualify for the compatibility shortlist.
    # Unresolved templates, POST semantics and write support need manual review.
    $highConfidenceMissing = @($detailArray | Where-Object {
        $_.CoverageStatus -eq 'MissingFromRegistryAndCode' -and $_.OperationKind -eq 'Read' -and
            !$_.AliasSource -and $_.OperationId -and $_.HasResponseSchema -and !$_.PendingSchema -and $_.PathTemplate -notmatch '\{'
    })

    $summary = [pscustomobject]@{
        ComparedAt = (Get-Date).ToUniversalTime().ToString('o')
        RepositoryRoot = $resolvedRepositoryRoot
        SpecRoot = $resolvedSpecRoot
        SpecOperationCount = $detailArray.Count
        RegistryOperationCount = $registryOperations.Count
        CmdletCount = $cmdletInventory.Count
        CoverageCounts = @(
            $detailArray |
                Group-Object CoverageStatus |
                Sort-Object Name |
                ForEach-Object {
                    [pscustomobject]@{
                        CoverageStatus = $_.Name
                        Count = $_.Count
                    }
                }
        )
        OperationKindCounts = @(
            $detailArray | Group-Object OperationKind | Sort-Object Name | ForEach-Object {
                [pscustomobject]@{ OperationKind = $_.Name; Count = $_.Count }
            }
        )
        PendingSchemaCount = $detailArray.Where({ $_.PendingSchema }).Count
        HighConfidenceMissingCount = $highConfidenceMissing.Count
        HighConfidenceMissingByFile = @(
            $highConfidenceMissing |
                Group-Object File |
                Sort-Object @{ Expression = 'Count'; Descending = $true }, @{ Expression = 'Name'; Descending = $false } |
                ForEach-Object {
                    [pscustomobject]@{
                        File = $_.Name
                        Count = $_.Count
                    }
                }
        )
    }

    $result = [pscustomobject]@{
        Summary = $summary
        SpecOperations = $specOperations
        RegistryOperations = $registryOperations
        CmdletInventory = $cmdletInventory
        Details = $detailArray
        HighConfidenceMissing = $highConfidenceMissing
    }

    if (-not [string]::IsNullOrWhiteSpace($resolvedOutputDirectory)) {
        $null = New-Item -Path $resolvedOutputDirectory -ItemType Directory -Force
        @($summary) | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $resolvedOutputDirectory 'm365-admin-spec-coverage-summary.json') -Encoding utf8
        ConvertTo-Json -InputObject $detailArray -Depth 20 | Set-Content -LiteralPath (Join-Path $resolvedOutputDirectory 'm365-admin-spec-coverage-details.json') -Encoding utf8
        ConvertTo-Json -InputObject $highConfidenceMissing -Depth 20 | Set-Content -LiteralPath (Join-Path $resolvedOutputDirectory 'm365-admin-spec-coverage-high-confidence.json') -Encoding utf8
    }

    return $result
}

if ($MyInvocation.InvocationName -ne '.') {
    if ([string]::IsNullOrWhiteSpace($SpecRoot)) {
        throw 'SpecRoot is required when Compare-M365AdminSpecCoverage.ps1 is invoked as a script.'
    }

    $comparison = Compare-M365AdminSpecCoverage -RepositoryRoot $RepositoryRoot -SpecRoot $SpecRoot -OutputDirectory $OutputDirectory
    if ($PassThru) {
        return $comparison
    }

    $comparison.Summary
}

