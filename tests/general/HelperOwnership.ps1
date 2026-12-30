using namespace System.Management.Automation.Language

function Get-DirectHttpCall ($File) {
    foreach ($call in $File.Ast.FindAll({ $args[0] -is [CommandAst] }, $true)) {
        $command = $call.GetCommandName()
        if ($command -match '(^|[\\/:])(Invoke-RestMethod|Invoke-WebRequest|irm|iwr|(curl|wget)(\.exe)?)$') {
            "$($File.Path) $command"
        }
    }
}

# Parse only the scripts the module loader dot-sources. A conditional definition
# or a local shadow must never satisfy another file's dependency.
function Read-OwnershipSource ([string]$Source, [string]$Path) {
    $errors = $null
    $ast = [Parser]::ParseInput($Source, $Path, [ref]$null, [ref]$errors)
    if ($errors) { throw "Parse error in $Path at line $($errors[0].Extent.StartLineNumber)" }
    $ast
}

function Get-ContainingFunction ($Node) {
    while ($Node -and $Node -isnot [FunctionDefinitionAst]) { $Node = $Node.Parent }
    $Node
}

function Find-ModuleIssue ($Scripts) {
    $definitions = @{}
    $locals = @()
    foreach ($path in $Scripts.Keys) {
        $ast = $Scripts[$path]
        foreach ($fn in $ast.FindAll({ $args[0] -is [FunctionDefinitionAst] }, $true)) {
            if ($fn.Parent -ne $ast.EndBlock) {
                if (Get-ContainingFunction $fn.Parent) { $locals += $fn }
                else { "$path conditional definition $($fn.Name)" }
                continue
            }
            if ($fn.Name -notmatch '^\w+-M365' -or $fn.IsFilter -or $fn.Name.Contains(':') -or $definitions.ContainsKey($fn.Name)) {
                "$path invalid or duplicate definition $($fn.Name)"
            }
            $definitions[$fn.Name] = $path
        }
    }
    foreach ($local in $locals) {
        if ($definitions.ContainsKey(($local.Name -split ':')[-1])) {
            "$($local.Extent.File) shadow $($local.Name)"
        }
    }

    foreach ($path in $Scripts.Keys) {
        $ast = $Scripts[$path]
        foreach ($attribute in $ast.FindAll({ $args[0] -is [AttributeAst] }, $true)) {
            if ($attribute.TypeName.Name -match '(^|\.)Alias(Attribute)?$' -and $attribute.Parent -isnot [ParameterAst]) {
                "$path command alias"
            }
        }
        $clientType = '(^|\.)(HttpClient|WebClient|WebRequest|HttpWebRequest)$'
        $publicHttp = $path -like 'functions/*' -and $path -ne 'functions/Invoke-M365AdminRestMethod.ps1'
        foreach ($cmd in $ast.FindAll({ $args[0] -is [CommandAst] }, $true)) {
            $name = ($cmd.GetCommandName() -split '[\\/:]')[-1]
            if ($name -in 'Set-Alias','New-Alias','sal','nal','Import-Alias','ipal','Invoke-Expression','iex','Invoke-Command','icm' -or $cmd.InvocationOperator -eq 'Dot') {
                "$path unreviewed command indirection $name"
            }
            if ($publicHttp -and $name -eq 'New-Object' -and $cmd.CommandElements.Where({
                $_ -is [StringConstantExpressionAst] -and $_.Value -match $clientType
            })) { "$path direct HTTP client" }
            if ($name -match '^\w+-M365' -and !$definitions.ContainsKey($name)) {
                "$path unresolved module call $name"
            }
        }
        if ($publicHttp) {
            foreach ($type in $ast.FindAll({ $args[0] -is [TypeExpressionAst] }, $true)) {
                if ($type.TypeName.Name -match $clientType) {
                    "$path direct HTTP client"
                }
            }
        }
    }
}

function Find-InfrastructureIssue ($Scripts) {
    # Every new file outside the feature tree needs an explicit owner. Only
    # the three generic files below have operation-level dependency rules.
    $other = @(
        'M365AdminCommandCatalog', 'M365AdminSettings', 'M365McpBridge', 'M365PortalConnection'
        'Invoke-M365PortalRequest', 'Invoke-M365PortalPostLandingBootstrap', 'Set-M365PortalConnectionSettings'
        'Get-M365AdminAccessToken', 'Complete-M365AdminPortalSignIn', 'Connect-M365AuthArtifacts'
        'ConvertFrom-M365Base64UrlSegment', 'Get-M365AdminLoginState', 'Get-M365JwtTokenMetadata'
        'Get-M365LoginPageConfig', 'New-M365EstsAuthenticationResult', 'Resolve-M365EstsUrl'
        'Resolve-M365TenantIdFromUsername', 'Invoke-M365SasAuthentication', 'Invoke-M365SsoAuthentication'
        'Invoke-M365BrowserAuthentication', 'Invoke-M365CredentialAuthentication', 'Invoke-M365PasskeyAuthentication'
        'Invoke-M365PhoneSignInAuthentication', 'Invoke-M365TemporaryAccessPassAuthentication'
    )
    $owners = @{
        M365AdminCache = @(
            'Copy-M365CacheValue','Get-M365CacheReadContext','Initialize-M365CacheReadContext'
            'Assert-M365CacheReadConnection','Get-M365Cache','Set-M365Cache','Clear-M365Cache'
        )
        M365AdminOutput = @(
            'Add-M365TypeName','ConvertTo-M365AdminResult','New-M365AdminResultBundle','Resolve-M365AdminOutput'
            'New-M365AdminUnavailableResult','New-M365AdminUnavailableResultFromError'
        )
        M365PortalTransport = @(
            'Assert-M365AdminPortalUri','Resolve-M365AdminPortalUri','Merge-M365PortalHeaderMap','Get-M365DefaultUserAgent'
            'Resolve-M365PortalRequestContext','Get-M365PortalContextHeaders','Get-M365HttpStatusFromMessage'
            'Get-M365SafeFailureDetail','Get-M365AdminPortalData','Invoke-M365AdminGraphRequest','Invoke-M365PowerPlatformRead'
        )
    }
    $dependencies = @{
        'Initialize-M365CacheReadContext' = 'Update-M365PortalConnectionSettings'
        'New-M365AdminUnavailableResult' = 'Get-M365SafeFailureDetail'
        'New-M365AdminUnavailableResultFromError' = 'Get-M365HttpStatusFromMessage'
        'Get-M365AdminPortalData' = @(
            'Assert-M365AdminSettingsReadback','Assert-M365CacheReadConnection','Clear-M365Cache','Get-M365Cache'
            'Initialize-M365CacheReadContext','Invoke-M365PortalRequest','Set-M365Cache'
        )
        'Invoke-M365AdminGraphRequest' = 'Assert-M365CacheReadConnection','Get-M365AdminAccessToken','Update-M365PortalConnectionSettings'
    }
    $moduleNames = @{}
    foreach ($path in $Scripts.Keys) {
        foreach ($definition in $Scripts[$path].EndBlock.Statements.Where({ $_ -is [FunctionDefinitionAst] })) {
            $moduleNames[$definition.Name] = $true
        }
        if ($path -notlike 'internal/functions/*' -or $path.StartsWith('internal/functions/features/')) { continue }
        $file = $path.Substring('internal/functions/'.Length) -replace '\.ps1$',''
        if ($file -notin $other -and !$owners.ContainsKey($file)) { "$path unclassified private file" }
    }
    foreach ($file in $owners.Keys) {
        $ast = $Scripts["internal/functions/$file.ps1"]
        if (!$ast) { "$file missing infrastructure"; continue }
        if ($ast.EndBlock.Statements.Where({ $_ -isnot [FunctionDefinitionAst] -and
            !($file -eq 'M365AdminCache' -and $_.Extent.Text -in @(
                '$script:m365CacheNextPruneAt = $null'
                '$script:m365DefaultDataCacheMinutes = 15'
                '$script:m365DataCacheMinutes = $script:m365DefaultDataCacheMinutes'
            )) })) {
            "$file unexpected executable setup"
        }
        $functions = @($ast.EndBlock.Statements | Where-Object { $_ -is [FunctionDefinitionAst] })
        if ($ast.FindAll({ $args[0] -is [FunctionDefinitionAst] }, $true).Count -ne $functions.Count) {
            "$file nested operation"
        }
        if (Compare-Object $owners[$file] @($functions.Name) -CaseSensitive) { "$file unexpected or missing operation" }
        foreach ($fn in $functions) {
            $http = @(Get-DirectHttpCall @{ Ast = $fn; Path = $fn.Name })
            if ($fn.Name -in 'Invoke-M365AdminGraphRequest','Invoke-M365PowerPlatformRead') {
                if ($http.Count -ne 1 -or $http[0] -ne "$($fn.Name) Invoke-RestMethod") { "$($fn.Name) dispatch changed" }
            }
            elseif ($http.Count) { "$($fn.Name) direct HTTP" }
            $calls = foreach ($cmd in $fn.FindAll({ $args[0] -is [CommandAst] }, $true)) {
                $callee = ($cmd.GetCommandName() -split '[\\/:]')[-1]
                if (($moduleNames.ContainsKey($callee) -or $callee -match '^\w+-M365') -and $callee -notin $owners[$file]) { $callee }
            }
            $expected = @($dependencies[$fn.Name] | Where-Object { $_ })
            if (Compare-Object $expected @($calls | Sort-Object -Unique)) { "$($fn.Name) unexpected or missing dependency" }
        }
        Find-FeaturePolicy $ast
    }
}

function Find-FeaturePolicy ([ScriptBlockAst]$Ast) {
    $permittedPaths = @{
        'Resolve-M365AdminPortalUri' = '/', '/$Path', 'https://admin.cloud.microsoft$Path'
        'Resolve-M365PortalRequestContext' = '/homepage'
        'Get-M365PortalContextHeaders' = @(
            '/homepage','/viva','/MicrosoftSearch','/Settings/enhancedRestore','/brandcenter'
            '/Settings/Services/:/Settings/L1/OfficeOnline','/Settings/OrganizationProfile/:/Settings/L1/DataLocation'
            'https://admin.cloud.microsoft/?','https://admin.cloud.microsoft/'
        )
        'Get-M365AdminPortalData' = '/','https://admin.cloud.microsoft{0}','https://admin.cloud.microsoft/{0}'
        'Invoke-M365AdminGraphRequest' = @(
            '/','/beta/$batch','/fd/msgraph/','https://admin.cloud.microsoft{0}'
            'https://admin.cloud.microsoft/fd/msgraph{0}','https://admin.cloud.microsoft/fd/msgraph/{0}'
        )
    }
    # Check executable literals rather than matching examples in comment help.
    foreach ($literal in $Ast.FindAll({
        $args[0] -is [StringConstantExpressionAst] -or $args[0] -is [ExpandableStringExpressionAst]
    }, $true)) {
        $value = $literal.Value
        $owner = (Get-ContainingFunction $literal).Name
        $route = $value -match '^(?:/|https?://)' -or $value -match '(?:^|/)(adminportal|admin/api|_api|fd|beta|v[0-9.]+|solutions|providers)/'
        if ($route -and $value -cnotin $permittedPaths[$owner]) { "$owner feature route" }
        if ($value -match '^M365\w+:') { "$owner concrete feature key" }
        if ($value -match 'Offboarding|EnhancedRestoreStatus') {
            "$owner misplaced restore interpretation"
        }
    }

    foreach ($param in $Ast.FindAll({ $args[0] -is [ParameterAst] }, $true)) {
        if ($param.Name.VariablePath.UserPath -match '^(Service|Feature|Workload|Product)(Name|Id)?$') {
            'feature selector parameter'
        }
    }
    foreach ($assignment in $Ast.FindAll({ $args[0] -is [AssignmentStatementAst] }, $true)) {
        if ($assignment.Left.Extent.Text -match '(\$|\.)CacheKey$' -and $assignment.Right.Extent.Text -ne '$CacheKey') {
            'feature cache assignment'
        }
    }
    # Keep the cache boundary explicit. Inspect the calls, never arbitrary
    # payloads, status lookup tables or return values that happen to be maps.
    foreach ($command in $Ast.FindAll({ $args[0] -is [CommandAst] }, $true)) {
        $name = ($command.GetCommandName() -split '[\\/:]')[-1]
        if ($name -notin 'Get-M365Cache','Set-M365Cache','Clear-M365Cache','Get-M365AdminPortalData') { continue }
        $elements = $command.CommandElements
        if ($elements.Where({ $_ -is [VariableExpressionAst] -and $_.Splatted })) {
            'unexpected cache splat'
            continue
        }
        $keys = @($elements.Where({ $_ -is [CommandParameterAst] -and $_.ParameterName -eq 'CacheKey' }))
        if ($keys.Count -ne 1) { 'missing explicit cache argument'; continue }
        $value = $keys[0].Argument ?? $elements[$elements.IndexOf($keys[0]) + 1]
        if ($value.Extent.Text -ne '$CacheKey') { 'feature cache argument' }
    }

    foreach ($switch in $Ast.FindAll({ $args[0] -is [SwitchStatementAst] }, $true)) {
        $owner = (Get-ContainingFunction $switch).Name
        $selector = $switch.Condition.Extent.Text
        if ("$owner $selector" -notin @(
            'Resolve-M365PortalRequestContext $AdminAppRequest'
            'Get-M365PortalContextHeaders $Context'
            'Clear-M365Cache $PSCmdlet.ParameterSetName'
            'New-M365AdminUnavailableResultFromError $httpStatusCode'
        )) { "$owner unexpected selector" }
    }
}

# Compare the grandfathered branches as syntax. Preserve quoted values and
# case while tolerating whitespace and comments outside literals.
function Get-PolicyTokens ([string]$Text) {
    $tokens = $null
    $null = [Parser]::ParseInput($Text, [ref]$tokens, [ref]$null)
    ($tokens | Where-Object Kind -NotIn 'NewLine','Comment','EndOfInput').Text -join ' '
}

function Find-RestoreAnchorIssue ($Transport) {
    $anchor = @'
if ($PSCmdlet.ParameterSetName -eq 'Path' -and $Path -ceq '/beta/$batch' -and
    $Method -eq 'Post' -and $requestContext -eq 'EnhancedRestore' -and
    -not $IncludeAuthorizationHeader -and $script:m365PortalConnection -and
    [guid]::TryParseExact([string]$script:m365PortalConnection.TenantId, 'D', [ref]$tenantGuid) -and
    $tenantGuid -ne [guid]::Empty) {
    $anchorTenantId = $tenantGuid
}
else {
    $graphToken = Get-M365AdminAccessToken -TokenType GraphAT -Scenario $GraphScenario -AdminAppRequest $AdminAppRequest
    $anchorTenantId = $graphToken.TenantId
}
'@
    $graph = $Transport.Find({ $args[0] -is [FunctionDefinitionAst] -and $args[0].Name -eq 'Invoke-M365AdminGraphRequest' }, $false)
    if (!$graph) { 'missing Graph operation'; return }
    $branches = @($graph.FindAll({
        $args[0] -is [IfStatementAst] -and $args[0].Extent.Text -match 'EnhancedRestore|/beta/\$batch|\$anchorTenantId\s*='
    }, $true))
    $writes = $graph.FindAll({
        $args[0] -is [AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$anchorTenantId'
    }, $true)
    $markers = $graph.FindAll({
        $args[0] -is [StringConstantExpressionAst] -and $args[0].Value -in 'EnhancedRestore','/beta/$batch'
    }, $true)
    if ($writes.Count -ne 2 -or $markers.Count -ne 2 -or $branches.Count -ne 1 -or (Get-PolicyTokens $branches[0].Extent.Text) -cne (Get-PolicyTokens $anchor)) {
        'unexpected tenant anchor branch'
    }
}

function Find-RestoreMappingIssue ($Feature) {
    $mapping = @'
switch ($response.id) {
    'GetOffboardingSiteProtectionUnits' { 'SiteOffboardingCount' }
    'GetOffboardingDriveProtectionUnits' { 'DriveOffboardingCount' }
    'GetOffboardingMailboxProtectionUnits' { 'MailboxOffboardingCount' }
}
'@
    $converter = @($Feature.EndBlock.Statements | Where-Object {
        $_ -is [FunctionDefinitionAst] -and $_.Name -eq 'ConvertTo-M365AdminEnhancedRestoreStatus'
    })
    if ($converter.Count -ne 1) { 'missing or duplicate restore converter'; return }
    $converter = $converter[0]
    $maps = @($converter.FindAll({ $args[0] -is [SwitchStatementAst] }, $true))
    if ($maps.Count -ne 1 -or (Get-PolicyTokens $maps[0].Extent.Text) -cne (Get-PolicyTokens $mapping)) {
        'unexpected restore mapping'
    }
}

function Find-AdapterIssue ($Scripts, $Worker, $Build) {
    $bindings = @(
        ,@($Worker,'Get-PortalContext','Get-M365McpPortalContext','M365McpBridge')
        ,@($Worker,'Invoke-PortalRead','Get-M365McpDomainPayload','M365McpBridge')
        ,@($Build,'Get-PublicCmdletMetadata','Get-M365AdminCommandCatalogGroupName','M365AdminCommandCatalog')
        ,@($Build,'Update-ReadmeCmdletTable','Get-M365AdminCommandCatalogGroupDefinitions','M365AdminCommandCatalog')
    )
    foreach ($edge in $bindings) {
        $adapter, $caller, $callee, $file = $edge
        $definitions = $Scripts["internal/functions/$file.ps1"].EndBlock.Statements
        if ($callee -notin $definitions.Name) { "missing adapter definition $callee" }
        $calls = $adapter.FindAll({ $args[0] -is [CommandAst] -and $args[0].GetCommandName() -eq $callee }, $true)
        if ($calls.Count -ne 1 -or (Get-ContainingFunction $calls[0]).Name -ne $caller) { "missing adapter call $callee" }
    }
}

function Find-CallbackIssue ($Scripts) {
    # Exact invocation expressions, with multiplicity, inside the owning function.
    $callbacks = @(
        'Get-M365AdminAgentSetting/Get-AgentSettingResult & $ScriptBlock'
        'Get-M365AdminCopilotOverview/Get-CopilotResult & $ScriptBlock'
        'Get-M365AdminCopilotSetting/Get-CopilotResult & $ScriptBlock'
        'Invoke-M365AdminSettingsReadback & $Readback'
        'Invoke-M365CredentialAuthentication & $handler.Uri'
        'Invoke-M365CredentialAuthentication & $handler.Body'
    )
    $actualCallbacks = foreach ($path in $Scripts.Keys) {
        foreach ($cmd in $Scripts[$path].FindAll({ $args[0] -is [CommandAst] }, $true)) {
            if (!$cmd.GetCommandName()) {
                $owner = Get-ContainingFunction $cmd
                $outer = Get-ContainingFunction $owner.Parent
                $label = if ($outer) { "$($outer.Name)/$($owner.Name)" } else { $owner.Name }
                "$label $($cmd.Extent.Text)"
            }
        }
    }
    if (Compare-Object $callbacks @($actualCallbacks) -CaseSensitive) { 'Unexpected or missing callback' }
}

function Find-ProfileIssue ($Transport) {
    $profiles = 'Homepage','Viva','MicrosoftSearch','EnhancedRestore','BrandCenter','OfficeOnline','DataLocation'
    $switches = $Transport.FindAll({ $args[0] -is [SwitchStatementAst] }, $true)
    $headers = @($switches.Where({ $_.Condition.Extent.Text -eq '$Context' }))
    $resolver = @($switches.Where({ $_.Condition.Extent.Text -eq '$AdminAppRequest' }))
    if ($headers.Count -ne 1 -or $resolver.Count -ne 1) { 'missing or duplicate profile switch'; return }
    foreach ($block in $headers + $resolver) {
        foreach ($clause in $block.Clauses) {
            if ($clause.Item1 -isnot [StringConstantExpressionAst]) { 'computed profile case'; return }
        }
    }
    if ($headers[0].Flags -ne 'None' -or $headers[0].Default -or (Compare-Object $profiles @($headers[0].Clauses.Item1.Value) -CaseSensitive)) {
        'unexpected header profiles'
    }
    $targets = 'MicrosoftSearch','EnhancedRestore','DataLocation','BrandCenter','OfficeOnline','Viva'
    $patterns = @(
        '^/MicrosoftSearch($|/)'
        '^/Settings/enhancedRestore($|/)'
        '^/Settings/OrganizationProfile/:/Settings/L1/DataLocation($|/)'
        '^/brandcenter($|/)'
        '^/Settings/Services/:/Settings/L1/OfficeOnline($|/)'
        '^/viva($|/)'
    )
    if ($resolver[0].Flags -ne 'Regex' -or $resolver[0].Clauses.Count -ne $patterns.Count -or
        (Get-PolicyTokens $resolver[0].Default.Extent.Text) -cne "{ return 'Homepage' }") {
        'unexpected context routes'
        return
    }
    for ($i = 0; $i -lt $patterns.Count; $i++) {
        $clause = $resolver[0].Clauses[$i]
        if ($clause.Item1.Value -cne $patterns[$i] -or
            (Get-PolicyTokens $clause.Item2.Extent.Text) -cne "{ return '$($targets[$i])' }") {
            'unexpected context mapping'
        }
    }
}
