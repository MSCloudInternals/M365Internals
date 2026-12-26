Describe 'typed output contract coverage' {
    It 'ensures public getters using Resolve-M365AdminOutput also use typed output helpers' {
        $moduleRoot = (Resolve-Path (Join-Path (Join-Path $global:testroot '..') 'M365Internals')).Path
        $publicFunctionPath = Join-Path $moduleRoot 'functions'
        $typedHelpers = 'Add-M365TypeName', 'ConvertTo-M365AdminResult', 'New-M365AdminResultBundle'
        $converters = @{}
        foreach ($file in Get-ChildItem -Path (Join-Path $moduleRoot 'internal/functions') -Filter '*.ps1' -File -Recurse) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $definitions = $ast.FindAll({
                $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                    $args[0].Name -like 'ConvertTo-*'
            }, $false)
            foreach ($definition in $definitions) {
                $converters[$definition.Name] = $definition.Body
            }
        }

        $typedCall = {
            $args[0] -is [System.Management.Automation.Language.CommandAst] -and
                $args[0].GetCommandName() -in $typedHelpers
        }
        $outliers = foreach ($file in Get-ChildItem -Path $publicFunctionPath -Filter '*.ps1' -File) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
            $calls = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
            $commands = foreach ($call in $calls) { $call.GetCommandName() }
            if ('Resolve-M365AdminOutput' -in $commands -and -not $ast.Find($typedCall, $true)) {
                # A getter can delegate shaping to its corresponding internal converter.
                $converter = $file.BaseName -replace '^Get-', 'ConvertTo-'
                if ($converter -in $commands -and $converters.ContainsKey($converter) -and
                    $converters[$converter].Find($typedCall, $false)) {
                    continue
                }
                $file.BaseName
            }
        }

        @($outliers) | Should -BeNullOrEmpty
    }
}

InModuleScope M365Internals {
    Describe 'ConvertTo-M365AdminResult field projection' {
        BeforeAll {
            $shape = @{ TypeName = 'M365Admin.Test'; Category = 'Fixture'; ItemName = 'Wrapper item' }
        }

        It 'keeps the default and raw scalar for JSON <Json>' -ForEach @(
            @{ Json = 'false'; Expected = $false }
            @{ Json = '42'; Expected = 42L }
            @{ Json = '"text"'; Expected = 'text' }
        ) {
            $payload = ConvertFrom-Json -InputObject $Json -NoEnumerate
            $result = ConvertTo-M365AdminResult @shape -InputObject $payload
            $outputArgs = @{ DefaultValue = $result; RawValue = $result.RawData }
            $default = Resolve-M365AdminOutput @outputArgs

            $default.PSObject.Properties.Name | Should -Be @('ItemName', 'Category', 'Value', 'RawData')
            $default.Value | Should -BeExactly $Expected
            $default.Value.GetType() | Should -Be $Expected.GetType()
            Resolve-M365AdminOutput @outputArgs -Raw | Should -BeExactly $Expected
            Resolve-M365AdminOutput @outputArgs -RawJson | Should -BeExactly $Json
        }

        It 'keeps JSON <Json> as Items without array metadata' -ForEach @(
            @{ Json = '[]' }
            @{ Json = '[false]' }
            @{ Json = '[42,"text",null]' }
        ) {
            $payload = ConvertFrom-Json -InputObject $Json -NoEnumerate
            $result = ConvertTo-M365AdminResult @shape -InputObject $payload

            $result.PSObject.Properties.Name | Should -Be @('ItemName', 'Category', 'Items', 'RawData')
            ($result.Items -is [array]) | Should -BeTrue
            ConvertTo-Json -InputObject $result.Items -Compress | Should -BeExactly $Json
            [object]::ReferenceEquals($result.RawData, $payload) | Should -BeTrue
            $raw = @(Resolve-M365AdminOutput -DefaultValue $result -RawValue $result.RawData -Raw)
            ConvertTo-Json -InputObject $raw -Compress | Should -BeExactly $Json
        }

        It 'reserves explicit <Field> and its aliases when shaping <Json>' -ForEach @(
            @{ Json = 'false'; Field = 'Value' }
            @{ Json = '[42]'; Field = 'Items' }
        ) {
            $payload = ConvertFrom-Json -InputObject $Json -NoEnumerate
            $extra = @{ $Field = 'explicit'; "${Field}Data" = 'alias' }
            $result = ConvertTo-M365AdminResult @shape -InputObject $payload -AdditionalProperties $extra

            $result.$Field | Should -Be 'explicit'
            $result."${Field}Data" | Should -Be 'alias'
            ConvertTo-Json -InputObject $result."${Field}DataData" -Compress | Should -BeExactly $Json
        }

        It 'retains additional properties and reserved metadata for null' {
            $extra = @{ Enabled = $false; RawData = 'ignored'; Category = 'ignored' }
            $result = ConvertTo-M365AdminResult @shape -InputObject $null -AdditionalProperties $extra

            $result.PSObject.Properties.Name | Should -Be @('ItemName', 'Category', 'Endpoint', 'Enabled', 'RawData')
            $result.Enabled | Should -BeFalse
            $result.Category | Should -Be 'Fixture'
            ($null -eq $result.RawData) | Should -BeTrue
            $result.PSObject.TypeNames[0] | Should -Be 'M365Admin.Test'
            $result.PSObject.TypeNames | Should -Contain 'M365Admin.GenericResult'
        }

        It 'preserves explicit note properties on a wrapped array' {
            $payload = ConvertFrom-Json '[1,2]' -NoEnumerate
            Add-Member -InputObject $payload -NotePropertyName Label -NotePropertyValue 'sample'
            $result = ConvertTo-M365AdminResult @shape -InputObject $payload

            $result.Label | Should -Be 'sample'
            $result.Items | Should -Be @(1, 2)
            $result.PSObject.Properties.Name | Should -Not -Contain 'Rank'
        }

        It 'projects JSON object fields including explicit Value and Items' {
            $payload = ConvertFrom-Json '{"Value":false,"Items":[42],"Name":"sample"}'
            $result = ConvertTo-M365AdminResult @shape -InputObject $payload

            $result.Value | Should -BeFalse
            $result.Items[0] | Should -Be 42
            $result.Name | Should -Be 'sample'
        }

        It 'retains payload fields that collide with metadata and existing aliases' -ForEach @(
            @{ UseDictionary = $false }
            @{ UseDictionary = $true }
        ) {
            $fields = [ordered]@{
                ItemName = 'Provider item'
                ItemNameData = 'Provider alias'
                RawData = 'Provider value'
                RawDataData = 'Provider raw alias'
            }
            $payload = $fields
            if (-not $UseDictionary) {
                $payload = [pscustomobject]$fields
            }

            $result = ConvertTo-M365AdminResult -InputObject $payload -TypeName 'M365Admin.Test' -Category 'Fixture' -ItemName 'Wrapper item'

            $result.ItemName | Should -Be 'Wrapper item'
            $result.ItemNameData | Should -Be 'Provider alias'
            $result.ItemNameDataData | Should -Be 'Provider item'
            $result.RawDataData | Should -Be 'Provider raw alias'
            $result.RawDataDataData | Should -Be 'Provider value'
            [object]::ReferenceEquals($result.RawData, $payload) | Should -BeTrue
        }
    }
}

Describe 'Get-M365AdminPartnerRelationship output contracts' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Partner = 'DAP' }
        } -ParameterFilter { $Path -like '*partnerType=DAP' }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Partner = 'GDAP' }
        } -ParameterFilter { $Path -like '*partnerType=GDAP' }
    }

    It 'keeps typed default and leaf results' {
        $result = Get-M365AdminPartnerRelationship

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerRelationship'
        $result.DAP.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerClient.DAP'
        $result.GDAP.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerClient.GDAP'
        (Get-M365AdminPartnerRelationship -Name GDAP -Raw).Partner | Should -Be 'GDAP'
    }

    It 'returns the two underlying payloads with <OutputSwitch>' -ForEach @(
        @{ OutputSwitch = 'Raw' }
        @{ OutputSwitch = 'RawJson' }
    ) {
        $outputArguments = @{ $OutputSwitch = $true }
        $result = Get-M365AdminPartnerRelationship -Force @outputArguments
        if ($OutputSwitch -eq 'RawJson') {
            $result = $result | ConvertFrom-Json
        }

        $result.DAP.PSObject.Properties.Name | Should -Be 'Partner'
        $result.DAP.Partner | Should -Be 'DAP'
        $result.GDAP.PSObject.Properties.Name | Should -Be 'Partner'
        $result.GDAP.Partner | Should -Be 'GDAP'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter { $Force }
    }
}
