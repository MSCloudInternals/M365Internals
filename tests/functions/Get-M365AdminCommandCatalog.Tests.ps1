Describe 'Get-M365AdminCommandCatalog' {
    It 'returns flattened catalog entries by default' {
        $result = Get-M365AdminCommandCatalog

        $catalogEntry = $result | Where-Object Cmdlet -eq 'Get-M365AdminCommandCatalog'
        $catalogEntry | Should -Not -BeNullOrEmpty
        $catalogEntry.PSObject.TypeNames | Should -Contain 'M365Admin.CommandCatalog.Entry'
        $catalogEntry.GroupKey | Should -Be 'PlatformAndUtilities'

        ($result | Where-Object Cmdlet -eq 'Set-M365AdminCompanySetting').GroupKey | Should -Be 'WriteOperations'
    }

    It 'classifies Disconnect-M365Portal under Authentication' {
        $entry = @(Get-M365AdminCommandCatalog -Group Authentication -CmdletName Disconnect-M365Portal)
        $entry | Should -HaveCount 1
        $entry[0].Kind | Should -BeExactly 'Disconnect'
        $entry[0].Synopsis | Should -BeExactly 'Releases the local Microsoft 365 portal connection.'
    }

    It 'declares the typed entries, grouped sections and JSON output' {
        $types = (Get-Command Get-M365AdminCommandCatalog).OutputType
        $types.Name | Should -Contain 'M365Admin.CommandCatalog.Entry'
        $types.Name | Should -Contain 'M365Admin.CommandCatalog.Group'
        $types.Type | Should -Contain ([string])
        $json = Get-M365AdminCommandCatalog -Group Authentication -CmdletName Disconnect-M365Portal -Raw -RawJson
        $json | Should -BeOfType [string]
        ($json | ConvertFrom-Json).Cmdlets.Cmdlet | Should -BeExactly 'Disconnect-M365Portal'
    }

    It 'returns grouped catalog sections in raw mode' {
        $result = Get-M365AdminCommandCatalog -Group OrgSettingsAndWorkloads -Raw

        $result | Should -HaveCount 1
        $result[0].PSObject.TypeNames | Should -Contain 'M365Admin.CommandCatalog.Group'
        $result[0].GroupKey | Should -Be 'OrgSettingsAndWorkloads'
        $result[0].Cmdlets.Cmdlet | Should -Contain 'Get-M365AdminAppSetting'
    }

    It 'loads help only for commands that match both filters' {
        Mock -ModuleName M365Internals Get-Help { [pscustomobject]@{ Synopsis = 'Fixture help' } }

        $result = @(Get-M365AdminCommandCatalog -Group PlatformAndUtilities -CmdletName 'Get-M365AdminCommandCatalog')
        $result | Should -HaveCount 1
        $result[0].Synopsis | Should -Be 'Fixture help'
        Should -Invoke -ModuleName M365Internals Get-Help -Times 1 -Exactly
        Should -Invoke -ModuleName M365Internals Get-Help -Times 1 -Exactly -ParameterFilter { $Name -eq 'Get-M365AdminCommandCatalog' }
    }
}

Describe 'Privately imported command catalog' {
    BeforeAll {
        # The test runner reloads the .psm1 for internal tests. Load the manifest
        # in a clean runspace for the public exports and their actual format data.
        $manifest = (Resolve-Path "$PSScriptRoot/../../M365Internals/M365Internals.psd1").Path
        $shell = [powershell]::Create()
        try {
            $snapshot = $shell.AddScript({
                param($path)
                $ErrorActionPreference = 'Stop'
                $wrapper = New-Module -ArgumentList $path -ScriptBlock {
                    param($manifestPath)
                    $module = Import-Module $manifestPath -Scope Local -PassThru
                    function Get-PrivateCatalog { Get-M365AdminCommandCatalog }
                    Export-ModuleMember -Function Get-PrivateCatalog
                }
                & $wrapper {
                    $entries = @(Get-PrivateCatalog)
                    [pscustomobject]@{
                        Commands = $module.ExportedCommands
                        Entries = $entries
                        Groups = @(Get-M365AdminCommandCatalog -Raw)
                        Json = Get-M365AdminCommandCatalog -RawJson
                        Table = $entries | Out-String -Width 80
                    }
                }
            }).AddArgument($manifest).Invoke()[0]
            $shell.Streams.Error | Should -BeNullOrEmpty
        }
        finally { $shell.Dispose() }
    }

    It 'lists its own exports and their declared parameter metadata in every view' {
        $entries = $snapshot.Entries
        ($entries.Cmdlet | Sort-Object) | Should -BeExactly ($snapshot.Commands.Keys | Sort-Object)
        foreach ($entry in $entries) {
            $parameters = $snapshot.Commands[$entry.Cmdlet].Parameters
            $values = foreach ($attribute in $parameters['Name'].Attributes) {
                if ($attribute -is [System.Management.Automation.ValidateSetAttribute]) { $attribute.ValidValues }
            }
            ($entry.NameValues -is [array]) | Should -BeTrue -Because $entry.Cmdlet
            ($entry.NameValues -join ',') | Should -BeExactly ($values -join ',') -Because $entry.Cmdlet
            $entry.SupportsWhatIf | Should -Be $parameters.ContainsKey('WhatIf') -Because $entry.Cmdlet
            $entry.SupportsRawOutput | Should -Be ($parameters.ContainsKey('Raw') -and $parameters.ContainsKey('RawJson'))
            $entry.SupportsForce | Should -Be $parameters.ContainsKey('Force')
        }

        ConvertTo-Json -InputObject $snapshot.Groups.Cmdlets -Depth 30 |
            Should -BeExactly (ConvertTo-Json -InputObject $entries -Depth 30)
        $snapshot.Json | Should -BeExactly (ConvertTo-Json -InputObject $snapshot.Groups -Depth 30)
    }

    It 'renders every full name, selector count and capability in group order at width 80' {
        $table = $snapshot.Table
        $table | Should -Match 'Cmdlet +Names +Raw +Force +WhatIf'
        $lines = $table -split '\r?\n' | ForEach-Object { ($_.Trim() -replace ' +', ' ') }
        $rows = $lines | Where-Object { $_ -match '^[A-Za-z]+-' }
        $expected = foreach ($entry in $snapshot.Entries) {
            $entry.Cmdlet, $entry.NameValues.Count, $entry.SupportsRawOutput, $entry.SupportsForce, $entry.SupportsWhatIf -join ' '
        }
        $rows | Should -BeExactly $expected
        $definitions = InModuleScope M365Internals { Get-M365AdminCommandCatalogGroupDefinitions | Sort-Object Order }
        ($lines -like 'Group: *') | Should -BeExactly ($definitions | ForEach-Object { "Group: $($_.Title)" })
        foreach ($group in $snapshot.Groups) {
            $group.Cmdlets.Cmdlet | Should -BeExactly ($group.Cmdlets.Cmdlet | Sort-Object)
        }
    }
}
