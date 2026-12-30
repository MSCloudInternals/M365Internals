Describe 'Get-M365AdminHealth' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                FutureField = [pscustomobject]@{ Enabled = $false; Entries = @() }
                Extra = @([pscustomobject]@{ Label = 'fixture' })
            }
        }
    }

    It 'reads <View> with one bodyless GET and preserves the envelope' -ForEach @(
        @{ View = 'MessageCenterMessages'; Endpoint = '/admin/api/messagecenter' }
        @{ View = 'MessageCenterDisplayPreferences'; Endpoint = '/admin/api/messagecenter/GetDisplayPreferences' }
        @{ View = 'MessageCenterPlannerIntegrationPreferences'; Endpoint = '/admin/api/messagecenter/GetPlannerIntegrationPreferences' }
        @{ View = 'MessageCenterPlannerIntegrationTaskSet'; Endpoint = '/admin/api/messagecenter/GetPlannerIntegrationTaskSet' }
        @{ View = 'MessageCenterConfiguration'; Endpoint = '/admin/api/messagecenter/configuration' }
        @{ View = 'ServiceHealthDisplayPreferences'; Endpoint = '/admin/api/servicehealth/getDisplayPreferences' }
        @{ View = 'ServiceHealthActiveCM'; Endpoint = '/admin/api/servicehealth/status/activeCM' }
    ) {
        $result = Get-M365AdminHealth -Name $View.ToLowerInvariant()

        $result.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.Health.$View"
        $result.PSObject.Properties.Name | Should -Be @('FutureField', 'Extra')
        $result.FutureField.Enabled | Should -BeFalse
        ($result.FutureField.Entries -is [array]) | Should -BeTrue
        $result.FutureField.Entries | Should -HaveCount 0
        ($result.Extra -is [array]) | Should -BeTrue
        $result.Extra[0].Label | Should -BeExactly 'fixture'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq $Endpoint -and $Method -eq 'Get' -and $null -eq $Body -and
            $CacheKey -ceq "M365AdminHealth:$View" -and -not $Force -and $PreserveJsonArray
        }
    }

    It 'encodes the filter once and sends explicit paging options for <View>' -ForEach @(
        @{ View = 'MessageCenterMessages'; Endpoint = '/admin/api/messagecenter' }
        @{ View = 'ServiceHealthActiveCM'; Endpoint = '/admin/api/servicehealth/status/activeCM' }
    ) {
        $expected = $Endpoint + '?$filter=Label%20eq%20%27A%26B%2B%23%25%27&$top=25&$skip=0'
        $null = Get-M365AdminHealth -Name $View -Skip 0 -Filter "Label eq 'A&B+#%'" -Top 25 -Force

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq $expected -and $Method -eq 'Get' -and $null -eq $Body -and $Force -and
            $CacheKey -cmatch "^M365AdminHealth:${View}:[0-9A-F]{64}$"
        }
    }

    It 'omits unbound options for <Query>' -ForEach @(
        @{ Options = @{ Skip = 5 }; Query = '$skip=5' }
        @{ Options = @{ Top = 0 }; Query = '$top=0' }
        @{ Options = @{ Filter = 'true' }; Query = '$filter=true' }
    ) {
        $null = Get-M365AdminHealth -Name MessageCenterMessages @Options

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq "/admin/api/messagecenter?$Query"
        }
    }

    It 'separates views, pages and case-sensitive filters in the cache while sharing keys across output modes' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Key = $CacheKey }
        }

        $keys = @(
            (Get-M365AdminHealth -Name MessageCenterMessages).Key
            (Get-M365AdminHealth -Name MessageCenterMessages -Skip 0).Key
            (Get-M365AdminHealth -Name MessageCenterMessages -Skip 1).Key
            (Get-M365AdminHealth -Name MessageCenterMessages -Top 1).Key
            (Get-M365AdminHealth -Name MessageCenterMessages -Filter "Label eq 'A'").Key
            (Get-M365AdminHealth -Name MessageCenterMessages -Filter "Label eq 'a'").Key
            (Get-M365AdminHealth -Name ServiceHealthActiveCM -Filter "Label eq 'a'").Key
        )
        $keys | Sort-Object -Unique | Should -HaveCount 7
        $raw = Get-M365AdminHealth -Name servicehealthactivecm -Filter "Label eq 'a'" -Raw -Force
        $raw.Key | Should -BeExactly $keys[-1]
    }

    It 'keeps the original Message Center summary intact in <Mode> mode' -ForEach @(
        @{ Mode = 'default'; Options = @{} }
        @{ Mode = 'raw'; Options = @{ Raw = $true } }
        @{ Mode = 'JSON'; Options = @{ RawJson = $true } }
        @{ Mode = 'both'; Options = @{ Raw = $true; RawJson = $true } }
    ) {
        $payload = [pscustomobject]@{
            StatusText = 'synthetic summary'
            ServiceStatus = @([pscustomobject]@{ Extra = 1 }, [pscustomobject]@{ Extra = 2 })
            Extension = $null
        }
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $payload }

        $result = Get-M365AdminHealth -Name MessageCenterMessages @Options
        if ($Options.RawJson) {
            $result | Should -BeOfType ([string])
            $result = ConvertFrom-Json -InputObject $result
        }
        elseif ($Options.Raw) {
            $result.PSObject.TypeNames | Should -Not -Contain 'M365Admin.Health.MessageCenterMessages'
        }
        $payload.PSObject.TypeNames | Should -Not -Contain 'M365Admin.Health.MessageCenterMessages'
        ($result | ConvertTo-Json -Depth 5) | Should -BeExactly ($payload | ConvertTo-Json -Depth 5)
    }

    It 'propagates the documented Planner preferences failure without inventing a response' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { throw 'Synthetic HTTP 404' }
        { Get-M365AdminHealth -Name MessageCenterPlannerIntegrationPreferences } | Should -Throw '*404*'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
    }

    It 'rejects all query options on <View> before reading' -ForEach @(
        @{ View = 'MessageCenterDisplayPreferences' }
        @{ View = 'MessageCenterPlannerIntegrationPreferences' }
        @{ View = 'MessageCenterPlannerIntegrationTaskSet' }
        @{ View = 'MessageCenterConfiguration' }
        @{ View = 'ServiceHealthDisplayPreferences' }
    ) {
        { Get-M365AdminHealth -Name $View -Top 1 } | Should -Throw '*only for*'
        { Get-M365AdminHealth -Name $View -Skip 0 } | Should -Throw '*only for*'
        { Get-M365AdminHealth -Name $View -Filter 'true' } | Should -Throw '*only for*'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'rejects unsupported views, options and invalid values before reading' {
        { Get-M365AdminHealth -Name MessageCenterActivities } | Should -Throw
        { Get-M365AdminHealth -Name ServiceHealthActiveCM -Select 'Label' } | Should -Throw
        { Get-M365AdminHealth -Name MessageCenterMessages -Top -1 } | Should -Throw
        { Get-M365AdminHealth -Name ServiceHealthActiveCM -Skip -1 } | Should -Throw
        { Get-M365AdminHealth -Name MessageCenterMessages -Filter ' ' } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }
}

Describe 'Get-M365AdminHealth array responses' {
    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Get-M365Cache {}
        Mock -ModuleName M365Internals Set-M365Cache {}
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            ConvertFrom-Json -InputObject $Json -NoEnumerate:$PreserveJsonArray
        }
    }

    It 'preserves <Size> items on fresh JSON, cached typed and raw reads' -ForEach @(
        @{ Size = 0; Json = '[]' }
        @{ Size = 1; Json = '[{"Label":"one"}]' }
        @{ Size = 2; Json = '[{"Label":"one"},{"Label":"two"}]' }
    ) {
        $fresh = Get-M365AdminHealth -Name ServiceHealthActiveCM -Force -RawJson
        $decoded = ConvertFrom-Json -InputObject $fresh -NoEnumerate
        ($decoded -is [array]) | Should -BeTrue
        $decoded.Count | Should -Be $Size
        ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $Json

        Mock -ModuleName M365Internals Get-M365Cache {
            [pscustomobject]@{ NotValidAfter = (Get-Date).ToUniversalTime().AddMinutes(5); Value = $decoded }
        } -ParameterFilter { $CacheKey -ceq 'M365AdminHealth:ServiceHealthActiveCM' }
        $typed = Get-M365AdminHealth -Name ServiceHealthActiveCM
        $raw = Get-M365AdminHealth -Name ServiceHealthActiveCM -Raw
        $typed.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Health.ServiceHealthActiveCM'
        $raw.PSObject.TypeNames | Should -Not -Contain 'M365Admin.Health.ServiceHealthActiveCM'
        ConvertTo-Json -InputObject $typed -Compress | Should -BeExactly $Json
        ConvertTo-Json -InputObject $raw -Compress | Should -BeExactly $Json
        Get-M365AdminHealth -Name ServiceHealthActiveCM -RawJson | Should -BeExactly $fresh
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri -ceq 'https://admin.cloud.microsoft/admin/api/servicehealth/status/activeCM' -and
            $Method -eq 'Get' -and $null -eq $Body -and $PreserveJsonArray
        }
    }
}
