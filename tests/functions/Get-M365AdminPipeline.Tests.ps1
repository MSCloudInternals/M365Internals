Describe 'Get-M365AdminPartnerClient pipeline output' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw "Unexpected partner request $Path"
        }
    }

    It 'wraps the DAP list once, streams raw clients in order and serializes the list once' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Id = 'first' }
            [pscustomobject]@{ Id = 'second' }
        } -ParameterFilter {
            $Path -ceq '/admin/api/partners/AOBOClients?partnerType=DAP' -and $CacheKey -ceq 'M365AdminPartnerClient:DAP'
        }

        $typed = @(Get-M365AdminPartnerClient)
        $typed.Count | Should -Be 1
        $typed[0].PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.PartnerClient.DAP'
        $typed[0].ItemName | Should -BeExactly 'DAP'
        $typed[0].Items.Id | Should -Be @('first', 'second')
        $typed[0].RawData.Id | Should -Be @('first', 'second')

        $raw = @(Get-M365AdminPartnerClient -Raw | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress })
        $raw | Should -Be @('{"Id":"first"}', '{"Id":"second"}')

        $json = @(Get-M365AdminPartnerClient -RawJson)
        $json.Count | Should -Be 1
        $json[0] | Should -BeOfType [string]
        $clients = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
        ConvertTo-Json -InputObject $clients -Compress | Should -BeExactly '[{"Id":"first"},{"Id":"second"}]'
    }

    It 'keeps a GDAP envelope with <Clients> intact in all views' -ForEach @(
        @{ Clients = '[]' }
        @{ Clients = '[{"Id":"one"}]' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Clients = ConvertFrom-Json -InputObject $Clients -NoEnumerate }
        } -ParameterFilter {
            $Path -ceq '/admin/api/partners/AOBOClients?partnerType=GDAP' -and $CacheKey -ceq 'M365AdminPartnerClient:GDAP' -and $Force
        }

        $typed = @(Get-M365AdminPartnerClient -PartnerType GDAP -Force)
        $typed.Count | Should -Be 1
        $typed[0].PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.PartnerClient.GDAP'
        ConvertTo-Json -InputObject $typed[0].Clients -Compress | Should -BeExactly $Clients

        $expected = '{"Clients":' + $Clients + '}'
        $raw = @(Get-M365AdminPartnerClient -PartnerType GDAP -Force -Raw)
        $raw.Count | Should -Be 1
        ConvertTo-Json -InputObject $raw[0] -Compress | Should -BeExactly $expected
        $json = @(Get-M365AdminPartnerClient -PartnerType GDAP -Force -RawJson)
        $json.Count | Should -Be 1
        $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
        ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $expected
    }
}

Describe 'Admin list views in a downstream pipeline' {
    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Get-M365Cache {}
        Mock -ModuleName M365Internals Set-M365Cache {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            ConvertFrom-Json -InputObject '[{"Id":1},{"Id":2}]' -NoEnumerate:$PreserveJsonArray
        }
    }

    It 'streams <View> rows in default and raw mode, then emits one JSON array with RawJson' -ForEach @(
        @{ View = 'ShadowAgents'; Command = 'Get-M365AdminAgent' }
        @{ View = 'SiteLists'; Command = 'Get-M365AdminEdgeSiteList' }
        @{ View = 'Notifications'; Command = 'Get-M365AdminEdgeSiteList' }
    ) {
        $typed = @(& $Command -Name $View | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress })
        $raw = @(& $Command -Name $View -Raw | ForEach-Object { ConvertTo-Json -InputObject $_ -Compress })
        $typed | Should -Be @('{"Id":1}', '{"Id":2}')
        $raw | Should -Be @('{"Id":1}', '{"Id":2}')
        $json = @(& $Command -Name $View -RawJson)
        $json.Count | Should -Be 1
        $rows = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
        ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly '[{"Id":1},{"Id":2}]'
    }

    Context 'Empty and singleton portal arrays' -ForEach @(
        @{ Payload = '[]' }
        @{ Payload = '[{"Id":1}]' }
    ) {
        BeforeEach {
            Mock -ModuleName M365Internals Invoke-M365PortalRequest {
                ConvertFrom-Json -InputObject $Payload -NoEnumerate:$PreserveJsonArray
            }
        }

        It 'keeps <Payload> in one partner wrapper and one JSON string while streaming raw clients' {
            $typed = @(Get-M365AdminPartnerClient)
            $typed.Count | Should -Be 1
            $typed[0].PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.PartnerClient.DAP'
            ConvertTo-Json -InputObject $typed[0].Items -Compress | Should -BeExactly $Payload
            ConvertTo-Json -InputObject $typed[0].RawData -Compress | Should -BeExactly $Payload

            $raw = @(Get-M365AdminPartnerClient -Raw)
            ConvertTo-Json -InputObject $raw -Compress | Should -BeExactly $Payload
            $json = @(Get-M365AdminPartnerClient -RawJson)
            $json.Count | Should -Be 1
            $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
            ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $Payload
        }

        It 'streams Edge <View> rows and serializes <Payload> as one array' -ForEach @(
            @{ View = 'SiteLists' }
            @{ View = 'Notifications' }
        ) {
            $rows = @(Get-M365AdminEdgeSiteList -Name $View)
            $raw = @(Get-M365AdminEdgeSiteList -Name $View -Raw)
            ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly $Payload
            ConvertTo-Json -InputObject $raw -Compress | Should -BeExactly $Payload
            $json = @(Get-M365AdminEdgeSiteList -Name $View -RawJson)
            $json.Count | Should -Be 1
            $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
            ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $Payload
        }

        It 'keeps both <Payload> arrays in the combined Edge result' {
            $combined = Get-M365AdminEdgeSiteList
            $combined.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.EdgeSiteList'
            ConvertTo-Json -InputObject $combined.SiteLists -Compress | Should -BeExactly $Payload
            ConvertTo-Json -InputObject $combined.Notifications -Compress | Should -BeExactly $Payload
            $json = Get-M365AdminEdgeSiteList -RawJson
            $decoded = ConvertFrom-Json -InputObject $json -NoEnumerate
            ConvertTo-Json -InputObject $decoded.SiteLists -Compress | Should -BeExactly $Payload
            ConvertTo-Json -InputObject $decoded.Notifications -Compress | Should -BeExactly $Payload
        }
    }

    It 'keeps the Edge site list and notification envelopes intact in combined raw output' {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            ConvertFrom-Json -InputObject '{"value":[]}' -NoEnumerate:$PreserveJsonArray
        } -ParameterFilter { $Uri -like '*/v2/emiesitelists' }
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            ConvertFrom-Json -InputObject '{"value":[{"Id":1}]}' -NoEnumerate:$PreserveJsonArray
        } -ParameterFilter { $Uri -like '*/v2/notifications' }

        $raw = @(Get-M365AdminEdgeSiteList -Raw)
        $raw.Count | Should -Be 1
        ConvertTo-Json -InputObject $raw[0].SiteLists -Compress | Should -BeExactly '{"value":[]}'
        ConvertTo-Json -InputObject $raw[0].Notifications -Compress | Should -BeExactly '{"value":[{"Id":1}]}'
    }

    It 'keeps the unavailable result for Edge notifications on <Response>' -ForEach @(
        @{ Response = 'null' }
        @{ Response = 'HTTP 404' }
    ) {
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            if ($Response -eq 'HTTP 404') { throw $Response }
            return $null
        }

        $result = Get-M365AdminEdgeSiteList -Name Notifications
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Name | Should -BeExactly 'Notifications'
        $result.Reason | Should -BeExactly 'TenantSpecific'
    }

    It 'passes the entire ServiceHealthActiveCM array to one pipeline iteration in <Mode> mode' -ForEach @(
        @{ Mode = 'default'; Options = @{} }
        @{ Mode = 'raw'; Options = @{ Raw = $true } }
    ) {
        $records = @(Get-M365AdminHealth -Name ServiceHealthActiveCM @Options | ForEach-Object {
            ConvertTo-Json -InputObject $_ -Compress
        })
        $records.Count | Should -Be 1
        $records[0] | Should -BeExactly '[{"Id":1},{"Id":2}]'
    }
}

Describe 'Get-M365AdminCommandCatalog pipeline output' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-Help { [pscustomobject]@{ Synopsis = 'Fixture' } }
    }

    It 'streams partner entries, groups them for Raw and preserves the singleton group array for RawJson' {
        $names = 'Get-M365AdminPartnerClient', 'Get-M365AdminPartnerRelationship'
        $entries = @(Get-M365AdminCommandCatalog -CmdletName 'Get-M365AdminPartner*')
        $entries.Count | Should -Be 2
        $entries.Cmdlet | Should -Be $names

        $groups = @(Get-M365AdminCommandCatalog -CmdletName 'Get-M365AdminPartner*' -Raw)
        $groups.Count | Should -Be 1
        $groups[0].PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CommandCatalog.Group'
        $groups[0].Cmdlets.Cmdlet | Should -Be $names

        $json = @(Get-M365AdminCommandCatalog -CmdletName 'Get-M365AdminPartner*' -RawJson)
        $json.Count | Should -Be 1
        $decoded = ConvertFrom-Json -InputObject $json[0] -NoEnumerate
        ($decoded -is [array]) | Should -BeTrue
        $decoded.Count | Should -Be 1
        $decoded[0].Cmdlets.Cmdlet | Should -Be $names
    }

    It 'matches repeated strings and command names in input order without expanding implicit patterns' {
        $getter = Get-Command Get-M365AdminCompanySetting
        $setter = Get-Command Set-M365AdminCompanySetting
        $records = $setter, $getter.Name.ToLowerInvariant(), $setter, [pscustomobject]@{ Name = $getter.Name }
        ($records | Get-M365AdminCommandCatalog).Cmdlet | Should -BeExactly @(
            $setter.Name, $getter.Name, $setter.Name, $getter.Name
        )
        $misses = '', ' ', $null, '*', [pscustomobject]@{ Name = 'Get-*' }, [pscustomobject]@{ CmdletName = '' }
        @($misses | Get-M365AdminCommandCatalog).Count | Should -Be 0
        Should -Invoke -ModuleName M365Internals Get-Help -Times 4 -Exactly
    }

    It 'keeps groups and JSON arrays separate per input, including misses and group exclusions' {
        $command = Get-Command Get-M365AdminCompanySetting
        $records = $command.Name, 'No-SuchCommand', 'Set-M365AdminCompanySetting', $command
        $groups = @($records | Get-M365AdminCommandCatalog -Group OrgSettingsAndWorkloads -Raw)
        $groups.Count | Should -Be 2
        $groups.CmdletCount | Should -Be @(1, 1)
        $groups.Cmdlets.Cmdlet | Should -BeExactly @($command.Name, $command.Name)

        $json = @($records | Get-M365AdminCommandCatalog -Group OrgSettingsAndWorkloads -Raw -RawJson)
        $single = ConvertTo-Json -InputObject @($groups[0]) -Depth 30
        $json | Should -BeExactly @($single, '[]', '[]', $single)
        Should -Invoke -ModuleName M365Internals Get-Help -Times 4 -Exactly
    }

    It 'emits no entries or groups and serializes an empty array for an unmatched command' {
        @(Get-M365AdminCommandCatalog -CmdletName 'No-SuchCommand').Count | Should -Be 0
        @(Get-M365AdminCommandCatalog -CmdletName 'No-SuchCommand' -Raw).Count | Should -Be 0
        Get-M365AdminCommandCatalog -CmdletName 'No-SuchCommand' -RawJson | Should -BeExactly '[]'
    }
}
