InModuleScope M365Internals {
    Describe 'Scoped billing and security reads' {
        BeforeEach {
            $script:previousScopedCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Get-M365PortalTenantId { throw 'Unexpected tenant lookup' }
            Mock Invoke-M365PortalRequest { throw "Unexpected request to $Uri" }
        }

        AfterEach {
            $script:m365CacheStore = $script:previousScopedCache
            Remove-Variable -Name previousScopedCache -Scope Script
        }

        It 'reads <View> with one bodyless GET across output modes and refreshes on Force' -ForEach @(
            @{
                Cmdlet = 'Get-M365AdminBillingSetting'
                View = 'LicensedProductAllotments'
                Options = @{
                    ProductId = 'Plan +é'
                    AllotmentSourceType = 'A=B#C'
                    AllotmentSourceState = '50% / 100%'
                    AllotmentSourceOwnerType = 'A&B+'
                }
                Route = '/fd/m365licensing/v3/licensedProducts/Plan%20%2B%C3%A9/allotments?allotmentSourceOwnerType=A%26B%2B&allotmentSourceState=50%25%20%2F%20100%25&allotmentSourceType=A%3DB%23C'
                Json = '{"value":[],"@odata.nextLink":"https://example.invalid/page2","extra":false}'
            }
            @{
                Cmdlet = 'Get-M365AdminSecuritySetting'
                View = 'CloudAppDiscoveryAggregatedAppsDetails'
                Options = @{ StreamId = 'Feed +é'; Filter = "category eq 'A&B+%20/#'" }
                Route = "/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams/Feed%20%2B%C3%A9/microsoft.graph.security.aggregatedAppsDetails(period=duration'P90D')" +
                    '?$filter=category%20eq%20%27A%26B%2B%2520%2F%23%27'
                Json = '{"@odata.context":"fixture","value":[{"id":"one","riskScore":0,"extra":null}],"@odata.nextLink":"https://example.invalid/page2"}'
            }
        ) {
            Mock Invoke-M365PortalRequest { ConvertFrom-Json -InputObject $Json } -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and $null -eq $Body
            }

            $typed = & $Cmdlet -Name $View.ToLowerInvariant() @Options
            $raw = & $Cmdlet $View @Options -Raw
            $decoded = & $Cmdlet $View @Options -Raw -RawJson | ConvertFrom-Json
            $typeName = $Cmdlet.Replace('Get-M365Admin', 'M365Admin.') + ".$View"
            $typed.PSObject.TypeNames[0] | Should -BeExactly $typeName
            $raw.PSObject.TypeNames | Should -Not -Contain $typeName
            if ($View -eq 'LicensedProductAllotments') {
                $typed.Endpoint | Should -BeExactly $Route
                $typed.ItemName | Should -BeExactly $View
                $typed.'@odata.nextLink' | Should -BeExactly $raw.'@odata.nextLink'
                ($typed.value -is [array]) | Should -BeTrue
                $typed = $typed.RawData
            }
            foreach ($page in $typed, $raw, $decoded) {
                ConvertTo-Json -InputObject $page -Depth 5 -Compress | Should -BeExactly $Json
            }
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
            $hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Route)))
            $script:m365CacheStore.Values.CacheKey | Should -BeExactly "$($Cmdlet.Substring(4)):${View}:$hash"

            $null = & $Cmdlet $View @Options -Force
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
        }

        It 'omits unbound billing options and distinguishes product and query case' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Route = $Uri } }
            $base = 'https://admin.cloud.microsoft/fd/m365licensing/v3/licensedProducts'
            foreach ($id in 'Product', 'product') {
                foreach ($options in @(
                    @{}
                    @{ AllotmentSourceOwnerType = 'Owner' }
                    @{ AllotmentSourceState = 'State' }
                    @{ AllotmentSourceType = 'Type' }
                    @{ AllotmentSourceType = 'type' }
                )) {
                    $expected = "$base/$id/allotments"
                    if ($options.Count) {
                        $key = @($options.Keys)[0]
                        $expected += '?a' + $key.Substring(1) + '=' + $options[$key]
                    }
                    (Get-M365AdminBillingSetting LicensedProductAllotments -ProductId $id @options).Route | Should -BeExactly $expected
                }
            }
            Should -Invoke Invoke-M365PortalRequest -Times 10 -Exactly
        }

        It 'uses only the fixed period and distinguishes stream and filter case' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Route = $Uri } }
            foreach ($id in 'Feed', 'feed') {
                $expected = "https://admin.cloud.microsoft/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams/$id/microsoft.graph.security.aggregatedAppsDetails(period=duration'P90D')"
                $options = @{ Name = 'CloudAppDiscoveryAggregatedAppsDetails'; StreamId = $id }
                (Get-M365AdminSecuritySetting @options).Route | Should -BeExactly $expected
                foreach ($category in 'Apps', 'apps') {
                    (Get-M365AdminSecuritySetting @options -Filter "category eq '$category'").Route |
                        Should -BeExactly ($expected + '?$filter=category%20eq%20%27' + $category + '%27')
                }
            }
            Should -Invoke Invoke-M365PortalRequest -Times 6 -Exactly
        }

        It 'keeps Name as the only positional parameter and mandatory only for security' {
            foreach ($cmdlet in 'Get-M365AdminBillingSetting', 'Get-M365AdminSecuritySetting') {
                $positional = (Get-Command $cmdlet).ParameterSets.Parameters | Where-Object Position -ge 0
                $positional.Name | Should -BeExactly 'Name'
                $positional.Position | Should -Be 0
                $positional.IsMandatory | Should -Be ($cmdlet -eq 'Get-M365AdminSecuritySetting')
            }
        }

        It 'rejects missing IDs and unrelated options before any lookup' {
            { Get-M365AdminBillingSetting LicensedProductAllotments } | Should -Throw '*ProductId*'
            { Get-M365AdminSecuritySetting CloudAppDiscoveryAggregatedAppsDetails -Filter 'true' } | Should -Throw '*StreamId*'
            { Get-M365AdminBillingSetting LicensedProductAllotments 'id' } | Should -Throw
            { Get-M365AdminSecuritySetting CloudAppDiscoveryAggregatedAppsDetails 'id' } | Should -Throw
            { Get-M365AdminBillingSetting -ProductId 'id' } | Should -Throw
            { Get-M365AdminBillingSetting CloudLicensingAllotments -AllotmentSourceOwnerType 'x' } | Should -Throw
            { Get-M365AdminBillingSetting BillingModel -AllotmentSourceState 'x' } | Should -Throw
            { Get-M365AdminBillingSetting LicenseRequestSummary -AllotmentSourceType 'x' } | Should -Throw
            { Get-M365AdminSecuritySetting CloudAppDiscoveryUploadedStreams -StreamId 'id' } | Should -Throw
            { Get-M365AdminSecuritySetting Pronouns -Filter 'true' } | Should -Throw
            { Get-M365AdminSecuritySetting CloudAppDiscoveryAggregatedAppsDetails -StreamId 'id' -Period P7D } | Should -Throw
            Should -Invoke Get-M365PortalTenantId -Times 0 -Exactly
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }

        It 'rejects unsafe path segments before transport' {
            foreach ($id in $null, '', ' ', '.', '..', ' .. ', 'a/b', 'a\b', 'a?b', 'a#b', '%2f', 'a%b', "a`nb", "x`u{85}y") {
                { Get-M365AdminBillingSetting LicensedProductAllotments -ProductId $id } | Should -Throw
                { Get-M365AdminSecuritySetting CloudAppDiscoveryAggregatedAppsDetails -StreamId $id } | Should -Throw
            }
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }

        It 'rejects blank and control characters in each query option before transport' {
            foreach ($invalid in $null, '', '  ', "a`tb", "a`n", "a`u{7f}b", "x`u{85}y") {
                foreach ($key in 'AllotmentSourceOwnerType', 'AllotmentSourceState', 'AllotmentSourceType') {
                    $options = @{ $key = $invalid }
                    { Get-M365AdminBillingSetting LicensedProductAllotments -ProductId 'id' @options } | Should -Throw
                }
                { Get-M365AdminSecuritySetting CloudAppDiscoveryAggregatedAppsDetails -StreamId 'id' -Filter $invalid } | Should -Throw
            }
            Should -Invoke Update-M365PortalConnectionSettings -Times 0 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 0 -Exactly
        }
    }
}
