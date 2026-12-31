InModuleScope M365Internals {
    Describe 'Get-M365AdminBillingSetting' {
        BeforeEach {
            $script:billingPreviousCache = $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest { throw "Unexpected request to $Uri" }
        }

        AfterEach {
            $script:m365CacheStore = $script:billingPreviousCache
            Remove-Variable -Name billingPreviousCache -Scope Script
        }

        It 'reads <View> with one bodyless GET and preserves the payload across output modes' -ForEach @(
            @{
                View = 'BillingModel'
                Route = '/admin/api/billing/BillingModel'
                Json = '{"Subscriptions":[],"OtherSubscriptions":[{"Name":"Example"}]}'
            }
            @{
                View = 'CloudLicensingAllotments'
                Route = '/fd/MSGraph/beta/admin/cloudLicensing/allotments'
                Json = '{"value":[{"id":"one","plans":[{"items":[]}]}],"@odata.nextLink":"https://example.invalid/allotments?$skiptoken=next%2Bpage"}'
            }
            @{
                View = 'LicenseRequestSummary'
                Route = '/admin/api/licenses/requests/summary'
                Json = '{"RequestCount":0,"Items":[]}'
            }
            @{
                View = 'PurchaseServiceFieldLedFlag'
                Route = '/fd/commerceapi/my-org/purchaseService.isFieldLedDeschutes'
                Json = '{"@odata.context":"fixture","value":false}'
            }
            @{
                View = 'MarketplaceOfferRecommendation'
                Route = '/admin/api/offerrec/marketplaceoffer'
                Json = '{"OfferRecommendationName":0,"Data":null,"PersonalizedContent":{"Extra":[]}}'
            }
        ) {
            Mock Invoke-M365PortalRequest { ConvertFrom-Json -InputObject $Json } -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and $null -eq $Body
            }

            $typed = Get-M365AdminBillingSetting -Name $View.ToLowerInvariant() -Force
            $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.BillingSetting.$View"
            $typed.ItemName | Should -BeExactly $View
            $typed.Category | Should -BeExactly 'Billing'
            $typed.Endpoint | Should -BeExactly $Route
            $raw = Get-M365AdminBillingSetting -Name $View -Raw
            $decoded = Get-M365AdminBillingSetting -Name $View -RawJson | ConvertFrom-Json
            foreach ($payload in $typed.RawData, $raw, $decoded) {
                ConvertTo-Json -InputObject $payload -Depth 5 -Compress | Should -BeExactly $Json
            }
            foreach ($field in $raw.PSObject.Properties) {
                ConvertTo-Json -InputObject $typed.($field.Name) -Depth 5 -Compress | Should -BeExactly (ConvertTo-Json -InputObject $field.Value -Depth 5 -Compress)
            }
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
        }

        It 'forwards one escaped token through the portal and refreshes only that page' {
            $route = 'https://admin.cloud.microsoft/fd/MSGraph/beta/admin/cloudLicensing/allotments'
            $link = 'https://graph.microsoft.com/beta/admin/cloudLicensing/allotments?$skiptoken=Ab%2Bcd%3D'
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ value = @(1); '@odata.nextLink' = $link } } -ParameterFilter { $Uri -ceq $route }
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ value = @() } } -ParameterFilter {
                $Method -eq 'Get' -and $Uri -ceq ($route + '?$skiptoken=Ab%2Bcd%3D')
            }
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ value = @(2) } } -ParameterFilter {
                $Uri -ceq ($route + '?$skiptoken=ab%2Bcd%3D')
            }

            $first = Get-M365AdminBillingSetting CloudLicensingAllotments
            $next = $first.'@odata.nextLink'
            $page = Get-M365AdminBillingSetting CloudLicensingAllotments -NextLink $next
            $page.Endpoint | Should -BeExactly '/fd/MSGraph/beta/admin/cloudLicensing/allotments'
            $page.RawData.value.Count | Should -Be 0
            $json = Get-M365AdminBillingSetting CloudLicensingAllotments -NextLink $next -RawJson
            ($json | ConvertFrom-Json).value.Count | Should -Be 0
            (Get-M365AdminBillingSetting CloudLicensingAllotments -NextLink $next.Replace('Ab','ab') -Raw).value[0] | Should -Be 2
            Get-M365AdminBillingSetting CloudLicensingAllotments -NextLink $next -Force | Out-Null
            (Get-M365AdminBillingSetting CloudLicensingAllotments -Raw).value[0] | Should -Be 1
            Should -Invoke Invoke-M365PortalRequest -Times 4 -Exactly
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly -ParameterFilter { $Uri -ceq ($route + '?$skiptoken=Ab%2Bcd%3D') }
        }

        It 'rejects unrelated origins, paths, queries and views before dispatch' {
            $link = 'https://graph.microsoft.com/beta/admin/cloudLicensing/allotments?$skiptoken=x'
            foreach ($bad in $link.Replace('graph.microsoft.com','example.invalid'), $link.Replace('allotments','other'),
                ($link + '&extra=1'), ($link + '#fragment'), ($link + '%zz'), $link.TrimEnd('x')) {
                { Get-M365AdminBillingSetting CloudLicensingAllotments -NextLink $bad } | Should -Throw '*NextLink*'
            }
            { Get-M365AdminBillingSetting -NextLink $link } | Should -Throw '*NextLink*'
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 0
        }

        It 'defaults to BillingModel and shares its cache with the explicit view' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Subscriptions = @() } }
            (Get-M365AdminBillingSetting).ItemName | Should -BeExactly 'BillingModel'
            $null = Get-M365AdminBillingSetting -Name BillingModel
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
        }

        It 'refreshes only the selected view when forced' {
            Mock Invoke-M365PortalRequest { [pscustomobject]@{} }
            $null = Get-M365AdminBillingSetting -Name BillingModel
            $null = Get-M365AdminBillingSetting -Name LicenseRequestSummary
            $null = Get-M365AdminBillingSetting -Name LicenseRequestSummary -Force
            $null = Get-M365AdminBillingSetting -Name BillingModel
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/billing/BillingModel'
            }
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/licenses/requests/summary'
            }
        }
    }
}
