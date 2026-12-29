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
    It 'finds its own exports when imported only inside a wrapper module' {
        $manifest = (Resolve-Path "$PSScriptRoot/../../M365Internals/M365Internals.psd1").Path
        $shell = [powershell]::Create()
        try {
            $result = $shell.AddScript({
                param($path)
                $ErrorActionPreference = 'Stop'
                $wrapper = New-Module -ArgumentList $path -ScriptBlock {
                    param($manifestPath)
                    Import-Module $manifestPath -Scope Local
                    function Get-PrivateCatalog { Get-M365AdminCommandCatalog }
                    Export-ModuleMember -Function Get-PrivateCatalog
                }
                & $wrapper { Get-PrivateCatalog }
            }).AddArgument($manifest).Invoke()
            $shell.Streams.Error | Should -BeNullOrEmpty
            $result | Should -HaveCount 81
            $result.Cmdlet | Should -Contain 'Get-M365AdminDomain'
            $result.Cmdlet | Should -Contain 'Disconnect-M365Portal'
        }
        finally { $shell.Dispose() }
    }
}
