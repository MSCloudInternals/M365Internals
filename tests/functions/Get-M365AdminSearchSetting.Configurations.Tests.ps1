InModuleScope M365Internals {
    Describe 'Get-M365AdminSearchSetting Configurations under strict mode' {
        BeforeDiscovery {
            $modes = @(
                @{ Mode = 'Default'; Options = @{} }
                @{ Mode = 'Raw'; Options = @{ Raw = $true } }
                @{ Mode = 'RawJson'; Options = @{ RawJson = $true } }
            )
        }

        BeforeEach {
            Mock Get-M365AdminPortalData {
                if ($Path -ceq '/admin/api/searchadminapi/configurations') {
                    throw 'HTTP 503 (ServiceUnavailable).'
                }
                if ($Path -ceq '/admin/api/searchadminapi/ConfigurationSettings') {
                    return $inventory
                }
                throw "Unexpected path $Path"
            }
        }

        It 'reports InvalidPayload alongside the direct failure for <Case>' -ForEach @(
            @{ Case = 'null inventory'; Inventory = $null }
            @{ Case = 'scalar inventory'; Inventory = 'invalid' }
            @{ Case = 'missing Settings'; Inventory = [pscustomobject]@{ Other = 1 } }
            @{ Case = 'missing dictionary key'; Inventory = @{} }
            @{ Case = 'null Settings'; Inventory = @{ Settings = $null } }
            @{ Case = 'empty Settings'; Inventory = @{ Settings = @() } }
            @{ Case = 'scalar Settings'; Inventory = @{ Settings = 42 } }
            @{ Case = 'missing SettingName'; Inventory = @{ Settings = [pscustomobject]@{ Other = 1 } } }
            @{ Case = 'malformed rows'; Inventory = [pscustomobject]@{
                Settings = @($null, 'invalid', 7, @{}, @{ SettingName = $null }, @{ SettingName = ' ' },
                    @{ SettingName = 1 }, @{ SettingName = @('array') }, @(@{ SettingName = 'nested' }))
            } }
        ) {
            Set-StrictMode -Version Latest
            $result = Get-M365AdminSearchSetting -Name Configurations -ErrorAction Stop
            $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
            $result.Reason | Should -BeExactly 'Transient'
            $result.HttpStatusCode | Should -Be 503
            $result.ConfigurationSettings.Reason | Should -BeExactly 'InvalidPayload'
            $result.ConfigurationSettings.HttpStatusCode | Should -BeNullOrEmpty
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 2
        }

        It 'keeps a single named dictionary as one setting when the direct body is null' {
            Mock Get-M365AdminPortalData { $null } -ParameterFilter {
                $Path -ceq '/admin/api/searchadminapi/configurations'
            }
            $inventory = [ordered]@{ Settings = [ordered]@{ SettingName = 'One'; PermissionLevel = 1 } }
            Set-StrictMode -Version Latest
            $result = Get-M365AdminSearchSetting -Name Configurations -ErrorAction Stop
            $result.DirectConfigurations.Reason | Should -BeExactly 'Transient'
            $result.DirectConfigurations.HttpStatusCode | Should -BeNullOrEmpty
            $result.ConfigurationCount | Should -Be 1
            ($result.ConfigurationSettings -is [array]) | Should -BeTrue
            $result.ConfigurationSettings[0].PermissionLevel | Should -Be 1
            $result.RawSettings.Settings.SettingName | Should -BeExactly $inventory.Settings.SettingName
        }

        It 'filters only the default list and preserves mixed inventory in <Mode> output' -ForEach $modes {
            $inventory = [pscustomobject]@{
                Settings = @(
                    $null
                    [pscustomobject]@{ SettingName = 'First'; Extra = 42 }
                    [pscustomobject]@{ Other = 'missing name' }
                    'invalid'
                    @{ SettingName = @('array') }
                    @{ SettingName = 'Second' }
                    @{ SettingName = ' ' }
                )
            }
            Set-StrictMode -Version Latest
            $result = Get-M365AdminSearchSetting -Name Configurations -ErrorAction Stop @Options
            if ($Mode -eq 'RawJson') {
                $result | Should -BeOfType [string]
                $result = ConvertFrom-Json -InputObject $result
            }
            $result.DirectConfigurations.HttpStatusCode | Should -Be 503
            $result.DirectConfigurations.Reason | Should -BeExactly 'Transient'
            if ($Mode -eq 'Default') {
                $result.Status | Should -BeExactly 'Fallback'
                $result.ConfigurationCount | Should -Be 2
                $result.ConfigurationSettings.SettingName | Should -BeExactly @('First', 'Second')
                $result.ConfigurationSettings[0].Extra | Should -Be 42
                $original = $result.RawSettings
            }
            else {
                $original = $result.ConfigurationSettings
            }
            $original.Settings.Count | Should -Be $inventory.Settings.Count
            $original.Settings[2].Other | Should -BeExactly 'missing name'
            $original.Settings[3] | Should -BeExactly 'invalid'
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 2
        }

        It 'keeps the direct 503 and inventory 403 separate in <Mode> output' -ForEach $modes {
            Mock Get-M365AdminPortalData { throw 'HTTP 403 (Forbidden). Provider detail.' } -ParameterFilter {
                $Path -ceq '/admin/api/searchadminapi/ConfigurationSettings'
            }
            Set-StrictMode -Version Latest
            $result = Get-M365AdminSearchSetting -Name Configurations -Force -ErrorAction Stop @Options
            if ($Mode -eq 'RawJson') { $result = ConvertFrom-Json -InputObject $result }
            $direct = if ($Mode -eq 'Default') { $result } else { $result.DirectConfigurations }
            $direct.HttpStatusCode | Should -Be 503
            $direct.Reason | Should -BeExactly 'Transient'
            $result.ConfigurationSettings.HttpStatusCode | Should -Be 403
            $result.ConfigurationSettings.Reason | Should -BeExactly 'AccessDenied'
            $result.ConfigurationSettings.Error | Should -BeExactly 'HTTP 403 (Forbidden).'
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 2
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 2 -ParameterFilter { $Force -and $Method -eq 'Get' }
        }
    }

    Describe 'Get-M365AdminSearchSetting Configurations cache and transport' {
        BeforeEach {
            $previous = @{}
            $previous.Session = $script:m365PortalSession
            $previous.Connection = $script:m365PortalConnection
            $previous.Headers = $script:m365PortalHeaders
            $previous.Cache = $script:m365CacheStore
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalConnection = $null
            $script:m365PortalHeaders = @{}
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-M365PortalPostLandingBootstrap {}

            $directUri = 'https://admin.cloud.microsoft/admin/api/searchadminapi/configurations'
            $inventoryUri = 'https://admin.cloud.microsoft/admin/api/searchadminapi/ConfigurationSettings'
            $bodies = @{
                $directUri = $null
                $inventoryUri = '{"Settings":[{"SettingName":"One"}]}'
            }
            $requests = [System.Collections.Generic.List[object]]::new()
            Mock Invoke-WebRequest {
                $requests.Add($PesterBoundParameters)
                if ($Uri -eq $directUri -and $null -eq $bodies[$directUri]) {
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::ServiceUnavailable)
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Synthetic failure', $response)
                }
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $bodies[$Uri.AbsoluteUri]
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $previous.Session
            $script:m365PortalConnection = $previous.Connection
            $script:m365PortalHeaders = $previous.Headers
            $script:m365CacheStore = $previous.Cache
        }

        It 'refreshes unusable inventory with Force and reuses the six settings on a warm fallback' {
            Set-StrictMode -Version Latest
            $bodies[$inventoryUri] = '{"Settings":[null,{}]}'
            $failed = Get-M365AdminSearchSetting -Name Configurations -ErrorAction Stop
            $failed.ConfigurationSettings.Reason | Should -BeExactly 'InvalidPayload'

            $rows = 1..6 | ForEach-Object { @{ SettingName = "Setting$_" } }
            $bodies[$inventoryUri] = ConvertTo-Json -InputObject @{ Settings = $rows }
            $fresh = Get-M365AdminSearchSetting -Name Configurations -Force -ErrorAction Stop
            $fresh.ConfigurationCount | Should -Be 6
            $fresh.DirectConfigurations.HttpStatusCode | Should -Be 503
            $fresh.ConfigurationSettings[0].SettingName = 'Changed locally'

            $warm = Get-M365AdminSearchSetting -Name Configurations -Raw -ErrorAction Stop
            $warm.DirectConfigurations.HttpStatusCode | Should -Be 503
            $warm.ConfigurationSettings.Settings.Count | Should -Be 6
            $warm.ConfigurationSettings.Settings[0].SettingName | Should -BeExactly 'Setting1'
            $requests.Uri.AbsoluteUri | Should -BeExactly @($directUri, $inventoryUri, $directUri, $inventoryUri, $directUri)
            foreach ($request in $requests) {
                $request.Method | Should -Be 'Get'
                $request.Headers['x-adminapp-request'] | Should -BeExactly '/MicrosoftSearch'
                $request.Headers['x-ms-mac-appid'] | Should -BeExactly '36051945-c7f8-4505-8a9b-23f8ba62271e'
            }
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
        }

        It 'returns a recovered direct response unchanged and caches it without another inventory read' {
            Set-StrictMode -Version Latest
            $fallback = Get-M365AdminSearchSetting -Name Configurations -ErrorAction Stop
            $fallback.Status | Should -BeExactly 'Fallback'

            $bodies[$directUri] = '{"SyntheticMarker":"recovered"}'
            $recovered = Get-M365AdminSearchSetting -Name Configurations -Force -ErrorAction Stop
            $recovered.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.SearchSetting.Configurations'
            $recovered.SyntheticMarker | Should -BeExactly 'recovered'
            $warm = Get-M365AdminSearchSetting -Name Configurations -RawJson -ErrorAction Stop
            ($warm | ConvertFrom-Json).SyntheticMarker | Should -BeExactly 'recovered'
            $requests.Uri.AbsoluteUri | Should -BeExactly @($directUri, $inventoryUri, $directUri)
        }
    }
}
