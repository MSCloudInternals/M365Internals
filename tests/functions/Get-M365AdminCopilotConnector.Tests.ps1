Describe 'Get-M365AdminCopilotConnector' {
    BeforeEach {
        $script:connectionsPath = '/fd/mssearchconnectors/v1.0/admin/connections/v2?filterActive=false&useCachedRead=true&includeFederatedConnections=true'
        $script:gallerySettingsPath = "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings(Path='',LogicalId='all')"
        $script:connectionsPayload = [pscustomobject]@{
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
                }
            )
        }

        $script:gallerySettingsPayload = [pscustomobject]@{
            LogicalId = 'all'
            Payload   = '{"DisplayName":"","IncludeConnectorResults":true,"Entities":[{"EntityType":"File","ContentSources":[{"Id":"All","Name":"All"}]},{"EntityType":"External","ContentSources":[],"ExcludedContentSources":[{"Id":"LSEGMCP01","Name":""}]}]}'
        }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                $script:connectionsPath {
                    return $script:connectionsPayload
                }
                $script:gallerySettingsPath {
                    return $script:gallerySettingsPayload
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }
    }

    It 'adds EnabledForUsers and VisibilityState based on gallery setting exclusions' {
        $result = Get-M365AdminCopilotConnector -Name Connections

        $result.connections[0].connectionId | Should -Be 'LSEGMCP01'
        $result.connections[0].EnabledForUsers | Should -BeFalse
        $result.connections[0].VisibilityState | Should -Be 'Off'
        $result.connections[1].connectionId | Should -Be 'GContactsMCP01'
        $result.connections[1].EnabledForUsers | Should -BeTrue
        $result.connections[1].VisibilityState | Should -Be 'On'
    }

    It 'matches exclusion IDs ordinally while ignoring case' {
        $script:connectionsPayload.connections[0].connectionId = 'abc'
        $script:connectionsPayload.connections[1].connectionId = "a`u{00ad}bc"
        $script:gallerySettingsPayload.Payload = '{"Entities":[{"EntityType":"External","ExcludedContentSources":[{"Id":"A\u00adBC"}]}]}'

        $result = Get-M365AdminCopilotConnector -Name Connections

        $result.connections[0].EnabledForUsers | Should -BeTrue
        $result.connections[1].EnabledForUsers | Should -BeFalse
    }

    It 'does not coerce a numeric <Source> ID into a string match' -ForEach @(
        @{ Source = 'connection'; Id = 123; Exclusions = '[{"Id":"123"}]' }
        @{ Source = 'exclusion'; Id = '123'; Exclusions = '[{"Id":123}]' }
    ) {
        $script:connectionsPayload.connections[0].connectionId = $Id
        $script:gallerySettingsPayload.Payload = '{"Entities":[{"EntityType":"External","ExcludedContentSources":' + $Exclusions + '}]}'

        $result = Get-M365AdminCopilotConnector -Name Connections

        $result.connections[0].EnabledForUsers | Should -BeNullOrEmpty
        $result.connections[0].VisibilityState | Should -Be 'Unknown'
    }

    It 'defaults connectors to enabled when the gallery settings payload has no external exclusions' {
        $script:gallerySettingsPayload = [pscustomobject]@{
            LogicalId = 'all'
            Payload   = '{"DisplayName":"","IncludeConnectorResults":true,"Entities":[{"EntityType":"File","ContentSources":[{"Id":"All","Name":"All"}]}]}'
        }

        $result = Get-M365AdminCopilotConnector -Name Connections

        $result.connections[0].EnabledForUsers | Should -BeTrue
        $result.connections[1].EnabledForUsers | Should -BeTrue
    }

    It 'returns an unknown visibility state when gallery settings cannot be read' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                $script:connectionsPath {
                    return $script:connectionsPayload
                }
                $script:gallerySettingsPath {
                    throw 'Response status code does not indicate success: 503 (Service Unavailable).'
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }

        $result = Get-M365AdminCopilotConnector -Name Connections

        $result.connections[0].EnabledForUsers | Should -Be $null
        $result.connections[0].VisibilityState | Should -Be 'Unknown'
    }

    It 'returns the raw connections payload unchanged when Raw is requested' {
        $result = Get-M365AdminCopilotConnector -Name Connections -Raw

        $result.connections[0].PSObject.Properties.Name | Should -Not -Contain 'EnabledForUsers'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq $script:connectionsPath
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -eq $script:gallerySettingsPath
        }
    }

    Context 'Statistics' {
        It 'returns unavailable in <Mode> mode without contacting the portal' -ForEach @(
            @{ Mode = 'Default'; Parameters = @{} }
            @{ Mode = 'Raw'; Parameters = @{ Raw = $true } }
            @{ Mode = 'RawJson'; Parameters = @{ RawJson = $true } }
        ) {
            $result = Get-M365AdminCopilotConnector -Name Statistics -Force @Parameters
            if ($Mode -eq 'RawJson') {
                $result = $result | ConvertFrom-Json -ErrorAction Stop
            }

            $result.Name | Should -BeExactly 'Statistics'
            $result.Status | Should -BeExactly 'Unavailable'
            $result.Reason | Should -BeExactly 'RetiredEndpoint'
            $result.DataBacked | Should -BeFalse
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
        }
    }

    Context 'YourConnections' {
        BeforeEach {
            $script:summaryPayload = [pscustomobject]@{ connectorCount = 1; summaryMetadata = 'summary' }
            $script:connectionsPayload = [pscustomobject]@{
                connections = @([pscustomobject]@{ connectionId = 'LSEGMCP01' })
                connectionMetadata = [pscustomobject]@{ source = 'test' }
            }

            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                return $script:summaryPayload
            } -ParameterFilter { $Path -eq '/admin/api/searchadminapi/UDTConnectorsSummary' }
        }

        It 'preserves the raw leaf bundle with <Mode>' -ForEach @(
            @{ Mode = 'Raw' }
            @{ Mode = 'RawJson' }
        ) {
            $expected = [pscustomobject]@{
                Summary = $script:summaryPayload
                Statistics = Get-M365AdminCopilotConnector -Name Statistics -Raw
                Connections = $script:connectionsPayload
            } | ConvertTo-Json -Depth 10 -Compress

            $parameters = @{ Name = 'YourConnections'; Force = $true; $Mode = $true }
            $result = Get-M365AdminCopilotConnector @parameters
            if ($Mode -eq 'RawJson') {
                $result = $result | ConvertFrom-Json -ErrorAction Stop
            }

            ($result.Connections.connections -is [array]) | Should -BeTrue
            $result | ConvertTo-Json -Depth 10 -Compress | Should -BeExactly $expected

            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly
            foreach ($selector in 'Summary', 'Connections') {
                Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                    $CacheKey -eq "M365AdminCopilotConnector:$selector" -and $Force
                }
            }
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
                $Path -eq $script:gallerySettingsPath
            }
        }

        It 'enriches connections by default using gallery settings' {
            $result = Get-M365AdminCopilotConnector -Name YourConnections

            $result.Summary.connectorCount | Should -Be 1
            $result.Statistics.Reason | Should -BeExactly 'RetiredEndpoint'
            $result.Connections.connections[0].EnabledForUsers | Should -BeFalse
            $result.Connections.connections[0].VisibilityState | Should -BeExactly 'Off'
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
                -not $Force
            }
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Path -eq $script:gallerySettingsPath
            }
        }
    }

    Context 'GallerySettings failures' {
        BeforeEach {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                throw 'Failed to retrieve M365 admin portal data for the requested endpoint. HTTP 500 (InternalServerError).'
            } -ParameterFilter { $Path -eq $script:gallerySettingsPath }
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                [pscustomobject]@{ connectorSummary = @() }
            } -ParameterFilter { $Path -eq '/admin/api/searchadminapi/UDTConnectorsSummary' }
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                [pscustomobject]@{ experience = 'Connectors' }
            } -ParameterFilter { $Path -eq '/fd/mssearchconnectors/v1.0/admin/AdminUxOptionsV2/Connectors?query=Connectors' }
        }

        It 'keeps the available connector data in <Name> with <Mode> output' -ForEach @(
            @{ Name = 'Gallery'; Mode = 'Default'; Parameters = @{} }
            @{ Name = 'Gallery'; Mode = 'Raw'; Parameters = @{ Raw = $true } }
            @{ Name = 'Gallery'; Mode = 'RawJson'; Parameters = @{ RawJson = $true } }
            @{ Name = 'All'; Mode = 'Default'; Parameters = @{} }
            @{ Name = 'All'; Mode = 'Raw'; Parameters = @{ Raw = $true } }
            @{ Name = 'All'; Mode = 'RawJson'; Parameters = @{ RawJson = $true } }
        ) {
            $result = Get-M365AdminCopilotConnector -Name $Name -Force @Parameters
            if ($Mode -eq 'RawJson') {
                $result = $result | ConvertFrom-Json -ErrorAction Stop
            }

            $gallery = $result
            if ($Name -eq 'All' -and $Mode -eq 'Default') {
                $gallery = $result.Gallery
                $result.YourConnections.Connections.connections[0].VisibilityState | Should -BeExactly 'Unknown'
                $result.YourConnections.Connections.connections[0].EnabledForUsers | Should -BeNullOrEmpty
            }
            elseif ($Name -eq 'All') {
                $result.Connections.connections[0].connectionId | Should -BeExactly 'LSEGMCP01'
            }

            $gallery.Summary.connectorSummary | Should -BeNullOrEmpty
            $gallery.Summary.PSObject.Properties.Name | Should -Contain 'connectorSummary'
            $gallery.AdminUxOptions.experience | Should -BeExactly 'Connectors'
            $gallery.GallerySettings.Status | Should -BeExactly 'Unavailable'
            $gallery.GallerySettings.Reason | Should -BeExactly 'Transient'
            $gallery.GallerySettings.HttpStatusCode | Should -Be 500
        }

        It 'surfaces the server error for an explicit settings read' {
            { Get-M365AdminCopilotConnector -Name GallerySettings -Raw } | Should -Throw '*HTTP 500*'
        }

        It 'surfaces an authorization error in the Gallery bundle' {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                throw 'HTTP 403 (Forbidden).'
            } -ParameterFilter { $Path -eq $script:gallerySettingsPath }

            { Get-M365AdminCopilotConnector -Name Gallery } | Should -Throw '*HTTP 403*'
        }
    }

    Context 'Recommendations' {
        BeforeAll {
            $script:recommendationsPath = '/fd/mssearchconnectors/v1.0/admin/connector-recommendations'
            $script:recommendationsPayload = Get-Content (Join-Path $PSScriptRoot '../fixtures/copilot-connectors/recommendations.json') -Raw | ConvertFrom-Json
        }

        BeforeEach {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                return $script:recommendationsPayload
            } -ParameterFilter { $Path -eq $script:recommendationsPath }
        }

        It 'returns the payload and delegates the queryless read to the shared cache' {
            $result = Get-M365AdminCopilotConnector -Name Recommendations

            [object]::ReferenceEquals($result, $script:recommendationsPayload) | Should -BeTrue
            ($result.recommendations -is [array]) | Should -BeTrue
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Path -eq $script:recommendationsPath -and
                $CacheKey -eq 'M365AdminCopilotConnector:Recommendations' -and
                -not $Force
            }
        }

        It 'passes Force through and preserves the payload in raw output modes' {
            $raw = Get-M365AdminCopilotConnector -Name Recommendations -Force -Raw
            [object]::ReferenceEquals($raw, $script:recommendationsPayload) | Should -BeTrue
            $json = Get-M365AdminCopilotConnector -Name Recommendations -Force -RawJson

            (($json | ConvertFrom-Json).recommendations -is [array]) | Should -BeTrue
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter {
                $Path -eq $script:recommendationsPath -and
                $CacheKey -eq 'M365AdminCopilotConnector:Recommendations' -and
                $Force
            }
        }

        It 'keeps recommendations out of default, All, and Gallery requests' {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                return [pscustomobject]@{ connections = @() }
            } -ParameterFilter { $Path -ne $script:recommendationsPath }

            (Get-M365AdminCopilotConnector).PSObject.Properties.Name -join ',' |
                Should -BeExactly 'YourConnections,Gallery'
            (Get-M365AdminCopilotConnector -Name All -Raw).PSObject.Properties.Name -join ',' |
                Should -BeExactly 'Summary,Statistics,Connections,AdminUxOptions,GallerySettings'
            (Get-M365AdminCopilotConnector -Name All -RawJson | ConvertFrom-Json).PSObject.Properties.Name -join ',' |
                Should -BeExactly 'Summary,Statistics,Connections,AdminUxOptions,GallerySettings'
            (Get-M365AdminCopilotConnector -Name Gallery).PSObject.Properties.Name -join ',' |
                Should -BeExactly 'Summary,Statistics,AdminUxOptions,GallerySettings'
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
                $Path -eq $script:recommendationsPath
            }
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
                $Path -eq '/fd/mssearchconnectors/v1.0/admin/connections/getStatistics'
            }
        }
    }
}


