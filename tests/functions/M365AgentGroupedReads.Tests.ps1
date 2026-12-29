Describe 'Grouped agent portal reads' {
    BeforeEach {
        InModuleScope M365Internals { Clear-M365Cache -All }
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            ConvertFrom-Json '{"settings":{"adminRoles":["Role1"],"allowOrgWideSharing":{"members":[{"id":"member"}]},"metaOSCopilotExtensibilitySettings":{"members":[{"id":"user"}]}},"items":[{"id":"original"}]}'
        }
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { [pscustomobject]@{ roles = @('Role1') } }
    }

    AfterEach {
        InModuleScope M365Internals { Clear-M365Cache -All }
    }

    It '<Command> reads each endpoint once when cold or forced and reuses warm cache entries' -ForEach @(
        @{ Command = 'Get-M365AdminAgent'; PortalReads = 6; RoleReads = 0 }
        @{ Command = 'Get-M365AdminAgentSetting'; PortalReads = 6; RoleReads = 1 }
    ) {
        $null = & $Command -Name All
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times $PortalReads -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times $RoleReads -Exactly

        $null = & $Command -Name All
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times $PortalReads -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times ($RoleReads * 2) -Exactly

        $null = & $Command -Name All -Force
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times ($PortalReads * 2) -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times ($RoleReads * 3) -Exactly
    }

    It 'uses canonical type names for mixed-case view selectors' {
        (Get-M365AdminAgent -Name registry).PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Agent.Registry'
        (Get-M365AdminAgent -Name MAPfrontier -Raw).PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Agent.MapFrontier.Raw'
    }

    It 'keeps agent view order, types and independent nested payloads' {
        $result = Get-M365AdminAgent -Name All -Force
        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly 'Registry,MapFrontier,Requests,Catalog'
        foreach ($view in $result.PSObject.Properties) {
            $view.Value.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.Agent.$($view.Name)"
        }

        $result.Registry.Settings.items[0].id = 'changed'
        $result.Registry.AgentInsights.items[0].id = 'changed'
        $result.Registry.RiskyAgents.items[0].id = 'changed'
        foreach ($view in ($result.MapFrontier, $result.Requests, $result.Catalog)) {
            $view.Settings.items[0].id | Should -BeExactly 'original'
            $view.AgentInsights.items[0].id | Should -BeExactly 'original'
            $view.RiskyAgents.items[0].id | Should -BeExactly 'original'
        }
        (Get-M365AdminAgent -Name Registry).Settings.items[0].id | Should -BeExactly 'original'
    }

    It 'keeps settings view order, types and independent nested payloads' {
        $result = Get-M365AdminAgentSetting -Name All -Force
        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly 'AllowedAgentTypes,Sharing,Templates,UserAccess'
        foreach ($view in $result.PSObject.Properties) {
            $view.Value.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.AgentSetting.$($view.Name)"
        }

        $result.AllowedAgentTypes.Extensibility.members[0].id = 'changed'
        $result.Sharing.Members[0].id = 'changed'
        $result.UserAccess.Members[0].id | Should -BeExactly 'user'
        $result.Sharing.RawSettings.settings.metaOSCopilotExtensibilitySettings.members[0].id | Should -BeExactly 'user'
        $result.UserAccess.RawSettings.settings.allowOrgWideSharing.members[0].id | Should -BeExactly 'member'
        (Get-M365AdminAgentSetting -Name UserAccess).Members[0].id | Should -BeExactly 'user'
    }

    It 'keeps <Command> grouped Raw and RawJson shapes and endpoint counts' -ForEach @(
        @{
            Command = 'Get-M365AdminAgent'
            Type = 'M365Admin.Agent.All.Raw'
            Properties = 'SharedSettings,RequestSettings,AgentInsights,RiskyAgents,Agents,CatalogItems'
            RoleReads = 0
        }
        @{
            Command = 'Get-M365AdminAgentSetting'
            Type = 'M365Admin.AgentSetting.Raw'
            Properties = 'SharedSettings,Templates'
            RoleReads = 2
        }
    ) {
        $raw = & $Command -Name All -Force -Raw
        $raw.PSObject.TypeNames[0] | Should -BeExactly $Type
        ($raw.PSObject.Properties.Name -join ',') | Should -BeExactly $Properties
        $json = & $Command -Name All -Force -RawJson
        (ConvertTo-Json -InputObject ($json | ConvertFrom-Json) -Depth 10 -Compress) |
            Should -BeExactly (ConvertTo-Json -InputObject $raw -Depth 10 -Compress)
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 12 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times $RoleReads -Exactly
    }

    It 'stops agent aggregation on a failed Registry endpoint' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Synthetic failure' } -ParameterFilter {
            $Uri -like '*/metrics/agents/risky?*'
        }

        { Get-M365AdminAgent -Name All -Force } | Should -Throw '*Failed to retrieve M365 admin portal data*'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 3 -Exactly
    }

    It 'stops settings aggregation on failed shared settings' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Synthetic failure' }

        { Get-M365AdminAgentSetting -Name All -Force } | Should -Throw '*Failed to retrieve M365 admin portal data*'
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'discards the <Command> aggregate if the connection is replaced during a leaf read' -ForEach @(
        @{ Command = 'Get-M365AdminAgent'; ReconnectUri = '*keys=MetaOSCopilotExtensibilitySettings,*' }
        @{ Command = 'Get-M365AdminAgentSetting'; ReconnectUri = '*/getagenttemplates' }
    ) {
        $module = Get-Module M365Internals
        $previousGeneration = & $module { $script:m365PortalConnectionGeneration }
        try {
            & $module { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
            Mock -ModuleName M365Internals Invoke-M365PortalRequest {
                & (Get-Module M365Internals) {
                    $script:m365PortalConnectionGeneration = [guid]::NewGuid()
                    Clear-M365Cache -All
                }
                [pscustomobject]@{ generation = 'replacement' }
            } -ParameterFilter { $Uri -like $ReconnectUri }

            { & $Command -Name All -Force } | Should -Throw '*portal connection changed*'
            { & $Command -Name All -Force -Raw } | Should -Throw '*portal connection changed*'
            { & $Command -Name All -Force -RawJson } | Should -Throw '*portal connection changed*'
        }
        finally {
            & $module { param ($Generation) $script:m365PortalConnectionGeneration = $Generation } $previousGeneration
        }
    }

    It 'retries a shared settings read that returned no data' {
        $settingsReads = [System.Collections.Generic.List[int]]::new()
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $settingsReads.Add(1)
            if ($settingsReads.Count -gt 1) {
                ConvertFrom-Json '{"settings":{"allowOrgWideSharing":{"members":[{"id":"member"}]}}}'
            }
        } -ParameterFilter { $Uri -like '*/fd/addins/api/v2/settings?*' }

        $result = Get-M365AdminAgentSetting -Name All -Force
        $result.AllowedAgentTypes.RawSettings | Should -BeNullOrEmpty
        $result.Sharing.Members[0].id | Should -BeExactly 'member'
        $settingsReads.Count | Should -Be 2
    }

    It 'keeps template failures local and completes the UserAccess view' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest { throw 'Synthetic failure' } -ParameterFilter {
            $Uri -like '*/getagenttemplates'
        }

        $result = Get-M365AdminAgentSetting -Name All -Force
        $result.Templates.Templates.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.UserAccess.Members[0].id | Should -BeExactly 'user'
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
    }
}
