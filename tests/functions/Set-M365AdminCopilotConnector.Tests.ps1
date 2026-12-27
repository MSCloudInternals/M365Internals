Describe 'Set-M365AdminCopilotConnector' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        $script:connectionsRawPayload = [pscustomobject]@{
            connections = @(
                [pscustomobject]@{
                    connectionId = 'LSEGMCP01'
                    connectionName = 'LSEG'
                    contentSourceDisplayName = 'LSEG'
                },
                [pscustomobject]@{
                    connectionId = 'GContactsMCP01'
                    connectionName = 'GoogleContacts'
                    contentSourceDisplayName = 'Google Contacts'
                },
                [pscustomobject]@{
                    connectionId = 'HubSpotMCP01'
                    connectionName = 'HubSpot'
                    contentSourceDisplayName = 'HubSpot'
                }
            )
        }

        $script:gallerySettingsRawPayload = [pscustomobject]@{
            LogicalId = 'all'
            Payload   = '{"DisplayName":"","IncludeConnectorResults":true,"Entities":[{"EntityType":"File","ContentSources":[{"Id":"All","Name":"All"}]}]}'
        }

        $script:refreshedConnections = [pscustomobject]@{
            connections = @(
                [pscustomobject]@{
                    connectionId = 'LSEGMCP01'
                    connectionName = 'LSEG'
                    contentSourceDisplayName = 'LSEG'
                    EnabledForUsers = $false
                    VisibilityState = 'Off'
                },
                [pscustomobject]@{
                    connectionId = 'GContactsMCP01'
                    connectionName = 'GoogleContacts'
                    contentSourceDisplayName = 'Google Contacts'
                    EnabledForUsers = $true
                    VisibilityState = 'On'
                },
                [pscustomobject]@{
                    connectionId = 'HubSpotMCP01'
                    connectionName = 'HubSpot'
                    contentSourceDisplayName = 'HubSpot'
                    EnabledForUsers = $true
                    VisibilityState = 'On'
                }
            )
        }

        Mock -ModuleName M365Internals Get-M365AdminCopilotConnector {
            switch ($Name) {
                'Connections' {
                    if ($Raw) {
                        return $script:connectionsRawPayload
                    }

                    return $script:refreshedConnections
                }
                'GallerySettings' {
                    return $script:gallerySettingsRawPayload
                }
                default {
                    throw "Unexpected connector payload name: $Name"
                }
            }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'previews disabling a connector without writing, invalidating the tenant cache or reading back with PassThru' {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }

        $result = Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $false -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Raw -and $Force }
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'GallerySettings' -and $Raw -and $Force }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { -not $Raw }
    }

    It 'leaves <Id> unchanged with PassThru=<ReadBack> and WhatIf=<Preview>' -ForEach @(
        @{ Id = 'GContactsMCP01'; Enabled = $true; ReadBack = $false; Preview = $false }
        @{ Id = 'GContactsMCP01'; Enabled = $true; ReadBack = $true; Preview = $false }
        @{ Id = 'GContactsMCP01'; Enabled = $true; ReadBack = $true; Preview = $true }
        @{ Id = 'LSEGMCP01'; Enabled = $false; ReadBack = $false; Preview = $false }
        @{ Id = 'LSEGMCP01'; Enabled = $false; ReadBack = $true; Preview = $false }
    ) {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }

        $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"External","ContentSources":[],"ExcludedContentSources":[{"Id":"LSEGMCP01","Name":""}]}]}'
        $result = Set-M365AdminCopilotConnector -ConnectionId $Id -Enabled $Enabled -PassThru:$ReadBack -WhatIf:$Preview -Confirm:$false

        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times (2 + [int]$ReadBack) -Exactly
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Raw -and $Force }
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'GallerySettings' -and $Raw -and $Force }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        if ($ReadBack) {
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Force -and -not $Raw }
            @($result).Count | Should -Be 1
            $result.connectionId | Should -Be $Id
            $result.EnabledForUsers | Should -Be $Enabled
        }
        else {
            $result | Should -BeNullOrEmpty
        }
    }

    It 'rejects <Label> before reading gallery settings' -ForEach @(
        @{ Label = 'ambiguous name'; Lookup = @{ ConnectionName = 'googlecontacts' }; Message = '*matched multiple connectors*GContactsMCP01*HubSpotMCP01*' }
        @{ Label = 'duplicate ID'; Lookup = @{ ConnectionId = 'lsegmcp01' }; Message = '*matched multiple connectors*' }
        @{ Label = 'duplicate ID behind unique name'; Lookup = @{ ConnectionName = 'LSEG' }; Message = '*matched multiple connectors*' }
        @{ Label = 'unknown ID'; Lookup = @{ ConnectionId = 'missing' }; Message = '*was not found*' }
    ) {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }
        $script:connectionsRawPayload.connections[2].contentSourceDisplayName = 'GoogleContacts'
        if ($Label -like 'duplicate ID*') {
            $script:connectionsRawPayload.connections[2].connectionId = 'LSEGMCP01'
        }

        { Set-M365AdminCopilotConnector @Lookup -Enabled $false -PassThru -Confirm:$false } | Should -Throw $Message

        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Raw -and $Force }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'does not normalize an empty External entity with Force=<UseForce>' -ForEach @(
        @{ UseForce = $false }
        @{ UseForce = $true }
    ) {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }
        $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"File"},{"EntityType":"External","ContentSources":[],"ExcludedContentSources":[]}]}'

        $result = Set-M365AdminCopilotConnector -ConnectionName 'Google Contacts' -Enabled $true -Force:$UseForce -PassThru -Confirm:$false

        $result.connectionId | Should -Be 'GContactsMCP01'
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Raw -and $Force }
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'GallerySettings' -and $Raw -and $Force }
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and -not $Raw -and $Force }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { $TenantId }
    }

    It 'rejects <Label> before writing or reading back' -ForEach @(
        @{ Label = 'invalid JSON'; Json = '{"Entities":' }
        @{ Label = 'an array wrapper'; Json = '[{"Entities":[]}]' }
        @{ Label = 'missing Entities'; Json = '{}' }
        @{ Label = 'duplicate keys'; Json = '{"Entities":[],"Entities":[]}' }
        @{ Label = 'case-ambiguous entity keys'; Json = '{"Entities":[],"entities":[]}' }
        @{ Label = 'a scalar entity collection'; Json = '{"Entities":{"EntityType":"External"}}' }
        @{ Label = 'a null entity'; Json = '{"Entities":[null]}' }
        @{ Label = 'missing entity type'; Json = '{"Entities":[{}]}' }
        @{ Label = 'multiple External entities'; Json = '{"Entities":[{"EntityType":"External"},{"EntityType":"external"}]}' }
        @{ Label = 'invalid source list'; Json = '{"Entities":[{"EntityType":"External","ContentSources":{}}]}' }
        @{ Label = 'null exclusions'; Json = '{"Entities":[{"EntityType":"External","ExcludedContentSources":null}]}' }
        @{ Label = 'a scalar exclusion'; Json = '{"Entities":[{"EntityType":"External","ExcludedContentSources":{"Id":"x"}}]}' }
        @{ Label = 'a missing ID'; Json = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{}]}]}' }
        @{ Label = 'a numeric ID'; Json = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":1}]}]}' }
        @{ Label = 'duplicate exclusion IDs'; Json = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":"LSEGMCP01"},{"Id":"lsegmcp01"}]}]}' }
    ) {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }
        $script:gallerySettingsRawPayload.Payload = $Json

        { Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -PassThru -Confirm:$false -ErrorAction SilentlyContinue } |
            Should -Throw '*gallery*'

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { -not $Raw }
    }

    It 'rejects a gallery record with <Label> as its logical ID' -ForEach @(
        @{ Label = 'a different string'; LogicalId = 'other' }
        @{ Label = 'a soft-hyphen lookalike'; LogicalId = "a`u{00ad}ll" }
        @{ Label = 'Boolean true'; LogicalId = $true }
        @{ Label = 'an array'; LogicalId = @('all') }
    ) {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }
        $script:gallerySettingsRawPayload.LogicalId = $LogicalId

        { Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -Confirm:$false } |
            Should -Throw '*gallery settings record for ALL*'

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'rejects a non-string inventory ID selected by name' {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }
        $script:connectionsRawPayload.connections[0].connectionId = 123

        { Set-M365AdminCopilotConnector -ConnectionName LSEG -Enabled $false -Confirm:$false } | Should -Throw '*valid connection ID*'

        Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
    }

    Context 'successful writes' {
        BeforeEach {
            Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
                [pscustomobject]@{ Success = $true }
            }
        }

        It 'removes only abc when a soft-hyphen ID follows it in the exclusions' {
            $script:connectionsRawPayload.connections[0].connectionId = 'abc'
            $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":"abc"},{"Id":"a\u00adbc","Name":"keep"}]}]}'

            Set-M365AdminCopilotConnector -ConnectionId ABC -Enabled $true -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                    [System.Text.Json.Nodes.JsonNode]::Parse('{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":"a\u00adbc","Name":"keep"}]}]}'),
                    [System.Text.Json.Nodes.JsonNode]::Parse($Body.Payload))
            }
        }

        It 'distinguishes soft hyphens in <Mode> lookup, uniqueness, no-op and readback' -ForEach @(
            @{ Mode = 'ID'; Lookup = @{ ConnectionId = 'ABC' } }
            @{ Mode = 'name'; Lookup = @{ ConnectionName = 'ABC' } }
        ) {
            $similar = "a`u{00ad}bc"
            $script:connectionsRawPayload.connections = @(
                [pscustomobject]@{ connectionId = $similar; connectionName = $similar; contentSourceDisplayName = $similar }
                [pscustomobject]@{ connectionId = 'abc'; connectionName = 'abc'; contentSourceDisplayName = 'abc' }
            )
            $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":"a\u00adbc"}]}]}'
            $script:refreshedConnections.connections = @(
                [pscustomobject]@{ connectionId = $similar; EnabledForUsers = $false }
                [pscustomobject]@{ connectionId = 'ABC'; EnabledForUsers = $true }
            )

            $result = Set-M365AdminCopilotConnector @Lookup -Enabled $true -PassThru -Confirm:$false

            [string]::Equals($result.connectionId, 'ABC', [StringComparison]::Ordinal) | Should -BeTrue
            $result.EnabledForUsers | Should -BeTrue
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        }

        It 'posts the observed Search vertical settings payload when disabling a connector by id' {
            $result = Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $false -Confirm:$false

            $expectedPayload = @'
{
    "DisplayName": "",
    "IncludeConnectorResults": true,
    "Entities": [
        { "EntityType": "File", "ContentSources": [{ "Id": "All", "Name": "All" }] },
        { "EntityType": "External", "ContentSources": [], "ExcludedContentSources": [{ "Id": "LSEGMCP01", "Name": "" }] }
    ]
}
'@
            $result.Success | Should -BeTrue
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Path -eq "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings" -and
                $Method -eq 'Post' -and
                $Body.Count -eq 3 -and
                $Body.LogicalId -ceq 'ALL' -and
                $Body.Path -eq ':' -and
                $Body.Payload -is [string] -and
                [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                    [System.Text.Json.Nodes.JsonNode]::Parse($Body.Payload),
                    [System.Text.Json.Nodes.JsonNode]::Parse($expectedPayload))
            }

            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $TenantId -eq 'tenant-1234'
            }
        }

        It 'uses both fresh records by default and appends without changing unrelated gallery data' {
            Mock -ModuleName M365Internals Get-M365AdminCopilotConnector -ParameterFilter { -not $Force } {
                throw 'Stale preflight'
            }
            $script:gallerySettingsRawPayload.Payload = @'
{
    "Updated":"2026-01-01T12:30:00.000+03:00",
    "Entities":[
        {"EntityType":"External","Other":null,"ContentSources":[{"Id":"A"}],
         "ExcludedContentSources":[{"Id":"HubSpotMCP01","Name":"HubSpot","Custom":[3,2,1]}]},
        {"EntityType":"File","Data":{"Number":12345678901234567890.1234}}
    ]
}
'@
            $expected = @'
{
    "Entities":[
        {"EntityType":"External","ContentSources":[{"Id":"A"}],"Other":null,
         "ExcludedContentSources":[{"Name":"HubSpot","Id":"HubSpotMCP01","Custom":[3,2,1]},{"Id":"LSEGMCP01","Name":""}]},
        {"Data":{"Number":12345678901234567890.1234},"EntityType":"File"}
    ],
    "Updated":"2026-01-01T12:30:00.000+03:00"
}
'@
            Set-M365AdminCopilotConnector -ConnectionName LSEG -Enabled $false -Confirm:$false | Out-Null

            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter { $Raw -and $Force }
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                    [System.Text.Json.Nodes.JsonNode]::Parse($expected),
                    [System.Text.Json.Nodes.JsonNode]::Parse($Body.Payload))
            }
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
        }

        It 'creates an absent exclusion list only when disabling the connector' {
            $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"External","ContentSources":[{"Id":"File"}]}]}'

            Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $true -Confirm:$false
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly

            Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                    [System.Text.Json.Nodes.JsonNode]::Parse('{"Entities":[{"EntityType":"External","ContentSources":[{"Id":"File"}],"ExcludedContentSources":[{"Id":"LSEGMCP01","Name":""}]}]}'),
                    [System.Text.Json.Nodes.JsonNode]::Parse($Body.Payload))
            }
        }

        It 'keeps empty extension fields when removing the last exclusion' {
            $script:gallerySettingsRawPayload.Payload = '{"Entities":[{"EntityType":"External","Other":null,"ContentSources":[],"ExcludedContentSources":[{"Id":"lsegmcp01"}]}]}'

            Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $true -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                    [System.Text.Json.Nodes.JsonNode]::Parse('{"Entities":[{"EntityType":"External","Other":null,"ContentSources":[],"ExcludedContentSources":[]}]}'),
                    [System.Text.Json.Nodes.JsonNode]::Parse($Body.Payload))
            }
        }

        It 'removes only the selected connector exclusion when enabling by display name' {
            $script:gallerySettingsRawPayload = [pscustomobject]@{
                LogicalId = 'all'
                Payload   = '{"DisplayName":"","IncludeConnectorResults":true,"Entities":[{"EntityType":"File","ContentSources":[{"Id":"All","Name":"All"}]},{"EntityType":"External","ContentSources":[],"ExcludedContentSources":[{"Id":"LSEGMCP01","Name":""},{"Id":"HubSpotMCP01","Name":""}]}]}'
            }

            Set-M365AdminCopilotConnector -ConnectionName 'Google Contacts' -Enabled $true -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly

            Set-M365AdminCopilotConnector -ConnectionName 'LSEG' -Enabled $true -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $payload = $Body.Payload | ConvertFrom-Json -Depth 50
                $externalEntity = @($payload.Entities | Where-Object { $_.EntityType -eq 'External' }) | Select-Object -First 1
                @($externalEntity.ExcludedContentSources | ForEach-Object { $_.Id }) -join ',' -eq 'HubSpotMCP01'
            }
        }

        It 'removes the external entity when enabling the final excluded connector' {
            $script:gallerySettingsRawPayload = [pscustomobject]@{
                LogicalId = 'all'
                Payload   = '{"DisplayName":"","IncludeConnectorResults":true,"Entities":[{"EntityType":"File","ContentSources":[{"Id":"All","Name":"All"}]},{"EntityType":"External","ContentSources":[],"ExcludedContentSources":[{"Id":"LSEGMCP01","Name":""}]}]}'
            }

            Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $true -Confirm:$false | Out-Null

            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                @((($Body.Payload | ConvertFrom-Json -Depth 50).Entities | Where-Object { $_.EntityType -eq 'External' })).Count -eq 0
            }
        }

        It 'returns the refreshed connector record when PassThru is used' {
            $result = Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $false -PassThru -Confirm:$false

            $result.connectionId | Should -Be 'LSEGMCP01'
            $result.EnabledForUsers | Should -BeFalse
            Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Name -eq 'Connections' -and $Force -and -not $Raw }
        }
    }

    Context 'connection guards' {
        BeforeEach {
            Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
            Mock -ModuleName M365Internals Invoke-RestMethod { [pscustomobject]@{ Success = $true } }
        }

        It 'stops before POST if refresh replaces the connection at dispatch' {
            Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {
                InModuleScope M365Internals { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
            }

            { Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -PassThru -Confirm:$false } |
                Should -Throw '*connection changed*'
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        }

        It 'clears the original tenant and returns the write result after a reconnect during POST' {
            Mock -ModuleName M365Internals Invoke-RestMethod {
                InModuleScope M365Internals {
                    $script:m365PortalConnectionGeneration = [guid]::NewGuid()
                    $script:m365PortalConnection.TenantId = 'replacement'
                }
                [pscustomobject]@{ Success = $true }
            }
            Mock -ModuleName M365Internals Get-M365PortalTenantId { InModuleScope M365Internals { $script:m365PortalConnection.TenantId } }

            $result = Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -PassThru -Confirm:$false

            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { -not $Raw }
            $result.Success | Should -BeTrue
        }

        It 'skips no-op readback if the connection changes while evaluating the gallery' {
            $script:gallerySettingsRawPayload = [pscustomobject]@{ LogicalId = 'all' }
            $script:gallerySettingsRawPayload | Add-Member -MemberType ScriptProperty -Name Payload -Value {
                InModuleScope M365Internals { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
                '{"Entities":[]}'
            }

            $result = Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $true -PassThru -WhatIf

            $result | Should -BeNullOrEmpty
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { -not $Raw }
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        }

        It 'checks the <Endpoint> cookie scope before requesting a refreshed record' -ForEach @(
            @{ Endpoint = 'inventory'; Scope = '/fd/mssearchconnectors/v1.0/admin/connections/v2' }
            @{ Endpoint = 'gallery'; Scope = "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/" }
        ) {
            InModuleScope M365Internals -Parameters @{ CookiePath = $Scope } {
                $script:m365PortalSession.Cookies.Add([net.cookie]::new('s.UserTenantId', [guid]::NewGuid().ToString(), $CookiePath, 'admin.cloud.microsoft'))
            }

            $result = Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $true -PassThru -Confirm:$false

            $result | Should -BeNullOrEmpty
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { -not $Raw }
        }

        It 'allows preview but prevents a write when the original tenant is unknown' {
            InModuleScope M365Internals { $script:m365PortalConnection.TenantId = $null }

            Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -WhatIf -PassThru | Should -BeNullOrEmpty
            { Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -Confirm:$false } | Should -Throw '*original tenant*'

            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 4 -Exactly -ParameterFilter { $Raw -and $Force }
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        }

        It 'preserves the generation check when preflight starts without a tenant' {
            InModuleScope M365Internals { $script:m365PortalConnection.TenantId = $null }
            Mock -ModuleName M365Internals Get-M365AdminCopilotConnector -ParameterFilter { $Name -eq 'Connections' -and $Raw } {
                InModuleScope M365Internals { $script:m365PortalConnectionGeneration = [guid]::NewGuid() }
                $script:connectionsRawPayload
            }

            { Set-M365AdminCopilotConnector -ConnectionId LSEGMCP01 -Enabled $false -Confirm:$false } | Should -Throw '*connection changed*'
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
        }
    }

    It 'stops before cache invalidation and readback after a redirected connector write' {
        InModuleScope M365Internals {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
        }
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Invoke-RestMethod {
            $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Found)
            $response.Headers.Location = [uri]'/admin/api/next'
            throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Redirect refused', $response)
        }

        try {
            {
                Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $false -PassThru -Confirm:$false -ErrorAction SilentlyContinue
            } | Should -Throw '*write outcome is unconfirmed*HTTP 302*'
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
            Should -Invoke Get-M365AdminCopilotConnector -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { $Name -eq 'Connections' -and -not $Raw }
        }
        finally {
            InModuleScope M365Internals {
                $script:m365PortalSession = $null
                $script:m365PortalHeaders = $null
            }
        }
    }
}
