using namespace System.Management.Automation.Language

Describe 'PowerShell helper ownership' {
    BeforeAll {
        . "$PSScriptRoot/HelperOwnership.ps1"
        $repo = (Resolve-Path "$PSScriptRoot/../..").Path
        $root = Join-Path $repo M365Internals
        $scripts = @{}
        foreach ($dir in 'functions','internal/functions') {
            foreach ($file in Get-ChildItem (Join-Path $root $dir) -Recurse -File -Filter '*.ps1') {
                $path = [IO.Path]::GetRelativePath($root, $file.FullName).Replace('\','/')
                $scripts[$path] = Read-OwnershipSource (Get-Content $file.FullName -Raw) $path
            }
        }
        $outputPath = 'internal/functions/M365AdminOutput.ps1'
        $outputAst = $scripts[$outputPath]
        $transport = $scripts['internal/functions/M365PortalTransport.ps1']
        $worker = Read-OwnershipSource (Get-Content "$repo/mcp/worker.ps1" -Raw) 'worker'
        $build = Read-OwnershipSource (Get-Content "$repo/build/Sync-CmdletDocumentation.ps1" -Raw) 'build'

        function Edit-SourceCopy ($Ast, [string]$From, [string]$To) {
            $text = $Ast.Extent.Text
            if (!$text.Contains($From)) { throw "Mutation site missing in $($Ast.Extent.File)" }
            Read-OwnershipSource ($text.Replace($From, $To)) $Ast.Extent.File
        }
    }

    It 'resolves literal module calls against unconditional definitions' {
        Find-ModuleIssue $scripts | Should -BeNullOrEmpty
        Find-CallbackIssue $scripts | Should -BeNullOrEmpty
    }

    It 'checks generic dependencies, feature placement and each retained exception' {
        Find-InfrastructureIssue $scripts | Should -BeNullOrEmpty
        Find-ProfileIssue $transport | Should -BeNullOrEmpty
        Find-RestoreExceptionIssue $transport $outputAst | Should -BeNullOrEmpty
    }

    It 'keeps both catalog and worker operations bound to their private definitions' {
        Find-AdapterIssue $scripts $worker $build | Should -BeNullOrEmpty
    }

    It 'accepts a new feature file with an inline signature, route and local helper' {
        $copy = $scripts.Clone()
        $path = 'internal/functions/features/Sample.ps1'
        $copy[$path] = Read-OwnershipSource @'
function Get-M365Sample($Name) {
    function Get-Label { 'Invoke-RestMethod' }
    Get-M365AdminPortalData -Path '/admin/api/example' -CacheKey 'M365Sample:Data'
}
'@ $path
        Find-ModuleIssue $copy | Should -BeNullOrEmpty
        Find-InfrastructureIssue $copy | Should -BeNullOrEmpty
    }

    It 'rejects <Case> in a public file' -ForEach @(
        @{ Case = 'a conditional definition'; Code = 'if ($false) { function Get-M365Sample {} }'; Issue = '*conditional definition*' }
        @{ Case = 'local shadowing'; Code = 'function Get-Sample { function Get-M365Cache {} }'; Issue = '*shadow*' }
        @{ Case = 'a scoped missing call'; Code = 'script:Get-M365Missing'; Issue = '*unresolved*' }
        @{ Case = 'a qualified missing call'; Code = 'M365Internals\Get-M365Missing'; Issue = '*unresolved*' }
        @{ Case = 'a computed command'; Code = '& $target'; Issue = '*callback*' }
        @{ Case = 'a lookup invocation'; Code = '& (Get-Command irm)'; Issue = '*callback*' }
        @{ Case = 'a dot invocation'; Code = '. $target'; Issue = '*callback*' }
        @{ Case = 'expression evaluation'; Code = 'iex $target'; Issue = '*indirection*' }
        @{ Case = 'an alias'; Code = 'Set-Alias fetch irm'; Issue = '*indirection*' }
        @{ Case = 'an HTTP client'; Code = '[Net.Http.HttpClient]::new()'; Issue = '*HTTP client*' }
        @{ Case = 'a command alias'; Code = 'function Get-Sample { [Alias("read")] param() }'; Issue = '*command alias*' }
    ) {
        $sample = Read-OwnershipSource $Code 'sample'
        if ($Issue -eq '*callback*') {
            $copy = $scripts.Clone()
            $copy['functions/Get-Sample.ps1'] = $sample
            Find-CallbackIssue $copy | Should -BeLike $Issue
        }
        else {
            $copy = @{
                'functions/Get-Sample.ps1' = $sample
                'internal/functions/M365AdminCache.ps1' = $scripts['internal/functions/M365AdminCache.ps1']
            }
            @(Find-ModuleIssue $copy) -like $Issue | Should -Not -BeNullOrEmpty
        }
    }

    It 'detects a missing converter while both callers survive' {
        $copy = $scripts.Clone()
        $definition = $outputAst.EndBlock.Statements.Where({ $_.Name -eq 'ConvertTo-M365AdminEnhancedRestoreStatus' })[0]
        $copy[$outputPath] = Edit-SourceCopy $outputAst $definition.Extent.Text ''
        $issues = @(Find-ModuleIssue $copy)
        $issues.Count | Should -Be 2
        $issues | Should -BeLike '*unresolved module call ConvertTo-M365AdminEnhancedRestoreStatus'
        Find-RestoreExceptionIssue $transport $copy[$outputPath] | Should -Be 'stale restore exception'
    }

    It 'rejects <Case> in an existing generic operation' -ForEach @(
        @{ Case = 'a new edge'; Code = 'Get-M365AdminGroup'; Issue = '*dependency*' }
        @{ Case = 'a second caller of an allowed edge'; Code = 'Get-M365HttpStatusFromMessage'; Issue = '*dependency*' }
        @{ Case = 'a route'; Code = "'/admin/api/example'"; Issue = '*feature route*' }
        @{ Case = 'a cache argument'; Code = "Get-M365Cache -CacheKey 'Sample'"; Issue = '*cache argument*' }
        @{ Case = 'a splat'; Code = '$p = @{ CacheKey = "Sample" }; Get-M365Cache @p'; Issue = '*cache splat*' }
        @{ Case = 'a computed key'; Code = '$p = @{ $key = "Sample" }'; Issue = '*computed*' }
        @{ Case = 'a selector'; Code = 'switch ($Service) { Foo { 1 } }'; Issue = '*selector*' }
        @{ Case = 'a second interpretation'; Code = "'SiteOffboardingCount'"; Issue = '*misplaced*' }
    ) {
        $copy = $scripts.Clone()
        $start = '$InputObject.PSObject.TypeNames.Insert(0, $TypeName)'
        $copy[$outputPath] = Edit-SourceCopy $outputAst $start ($start + [Environment]::NewLine + $Code + [Environment]::NewLine)
        @(Find-InfrastructureIssue $copy) -like $Issue | Should -Not -BeNullOrEmpty
    }

    It 'rejects broadening the anchor condition or adding a second branch' {
        foreach ($change in @(
            (Edit-SourceCopy $transport '$Method -eq ''Post''' '$Method -ne ''Delete''')
            (Edit-SourceCopy $transport '$tenantGuid = [guid]::Empty' 'if ($requestContext -eq "EnhancedRestore") { return }; $tenantGuid = [guid]::Empty')
        )) {
            Find-RestoreExceptionIssue $change $outputAst | Should -Be 'unexpected tenant anchor branch'
        }
    }

    It 'rejects a new response ID in the existing mapping' {
        $change = Edit-SourceCopy $outputAst 'switch ($response.id) {' 'switch ($response.id) { Extra { "NewCount" }'
        Find-RestoreExceptionIssue $transport $change | Should -Be 'unexpected restore mapping'
    }

    It 'rejects a deleted bridge definition, a lookup without a call and a lost documentation call' {
        $copy = $scripts.Clone()
        $null = $copy.Remove('internal/functions/M365McpBridge.ps1')
        @(Find-AdapterIssue $copy $worker $build).Count | Should -Be 2
        $noCall = Edit-SourceCopy $worker 'return Get-M365McpDomainPayload' 'return $null'
        Find-AdapterIssue $scripts $noCall $build | Should -BeLike '*call Get-M365McpDomainPayload'
        $noGroup = Edit-SourceCopy $build 'Group = Get-M365AdminCommandCatalogGroupName' 'Group = Get-Other'
        Find-AdapterIssue $scripts $worker $noGroup | Should -BeLike '*call Get-M365AdminCommandCatalogGroupName'
    }

    It 'selects the private bridge instead of the legacy fallback' {
        # Load only these repository function definitions. Never run the worker loop.
        $names = 'Get-PortalContext','Invoke-PortalRead','Test-SamePortal','Get-Text','Assert-Keys','Get-Limit'
        foreach ($name in $names) {
            $definition = $worker.EndBlock.Statements.Where({ $_ -is [FunctionDefinitionAst] -and $_.Name -eq $name })
            $definition.Count | Should -Be 1
            . ([scriptblock]::Create($definition[0].Extent.Text))
        }
        $service = 'm365'
        $portalModule = New-Module {
            $script:context = @{ Session = [object]::new(); Revision = [object]::new(); Tenant = 'sample'; Fingerprint = 'test' }
            function Get-M365McpPortalContext { $script:context }
            function Get-M365McpDomainPayload { ,@([pscustomobject]@{ Name = 'sample.invalid' }) }
            function Invoke-M365PortalRequest { throw 'unexpected legacy read' }
            Export-ModuleMember -Function @()
        }
        $binding = Get-PortalContext
        $binding.Tenant | Should -BeExactly 'sample'
        $response = Invoke-PortalRead -Operation domains -Arguments @{}
        $response.items.Count | Should -Be 1
        $response.items[0].name | Should -BeExactly 'sample.invalid'
    }

    It 'rejects an unclassified file and forwarding from generic infrastructure' {
        $copy = $scripts.Clone()
        $copy['internal/functions/Other.ps1'] = Read-OwnershipSource 'function Get-Other {}' 'Other'
        Find-InfrastructureIssue $copy | Should -BeLike '*unclassified*'
        $copy = $scripts.Clone()
        $copy[$outputPath] = Read-OwnershipSource ($outputAst.Extent.Text + [Environment]::NewLine +
            'function Get-M365Forward { Get-M365AdminGroup }') $outputPath
        @(Find-InfrastructureIssue $copy) -like '*unexpected or missing operation*' | Should -Not -BeNullOrEmpty
    }

    It 'permits the Restore feature destination and requires removal of the old exception' {
        $copy = $scripts.Clone()
        $definition = $outputAst.EndBlock.Statements.Where({ $_.Name -eq 'ConvertTo-M365AdminEnhancedRestoreStatus' })[0]
        $copy[$outputPath] = Edit-SourceCopy $outputAst $definition.Extent.Text ''
        $copy['internal/functions/features/M365AdminEnhancedRestore.ps1'] = Read-OwnershipSource $definition.Extent.Text 'feature'
        Find-ModuleIssue $copy | Should -BeNullOrEmpty
        Find-InfrastructureIssue $copy | Should -BeLike '*M365AdminOutput unexpected or missing operation*'
        Find-RestoreExceptionIssue $transport $copy[$outputPath] | Should -Be 'stale restore exception'
    }

    It 'rejects a profile extension and a service selector in an inline signature' {
        $change = Edit-SourceCopy $transport 'switch ($Context) {' 'switch ($Context) { Extra { @{} }'
        Find-ProfileIssue $change | Should -Be 'unexpected header profiles'
        $inline = Read-OwnershipSource 'function Get-Data($Service) { $Service }' 'example'
        Find-FeaturePolicy $inline | Should -Be 'feature selector parameter'
    }
}
