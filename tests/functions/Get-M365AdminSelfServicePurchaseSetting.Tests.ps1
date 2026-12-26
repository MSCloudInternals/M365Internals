InModuleScope M365Internals {
    Describe 'Get-M365AdminSelfServicePurchaseSetting' {
        BeforeEach {
            Set-Variable -Name previousCache -Value $script:m365CacheStore
            Set-Variable -Name previousSession -Value $script:m365PortalSession
            $script:m365CacheStore = @{}
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = '[{"ProductId":"alpha","Allowed":false},{"ProductId":"beta","Allowed":true}]'
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previousCache
            $script:m365PortalSession = $previousSession
        }

        It 'wraps multiple products once, streams raw products and caches a forced replacement' {
            $typed = Get-M365AdminSelfServicePurchaseSetting
            $typed.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.SelfServicePurchaseSetting'
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.GenericResult'
            $typed.ItemName | Should -BeExactly 'Products'
            $typed.Category | Should -BeExactly 'Self-service trials and purchases'
            $typed.Endpoint | Should -BeExactly '/admin/api/selfServicePurchasePolicy/products'

            $raw = @(Get-M365AdminSelfServicePurchaseSetting -Raw)
            $json = Get-M365AdminSelfServicePurchaseSetting -RawJson
            $json | Should -BeOfType ([string])
            $decoded = ConvertFrom-Json -InputObject $json -NoEnumerate
            foreach ($products in $typed.Items, $typed.RawData, $raw, $decoded) {
                $products.Count | Should -Be 2
                $products.ProductId | Should -BeExactly @('alpha', 'beta')
                $products[0].Allowed | Should -BeFalse
                $products[1].Allowed | Should -BeTrue
            }
            (Get-M365Cache -CacheKey 'M365AdminSelfServicePurchaseSetting:Products').Value.Count | Should -Be 2
            $raw[0].Allowed = $true
            (Get-M365AdminSelfServicePurchaseSetting).Items[0].Allowed | Should -BeFalse
            Should -Invoke Invoke-WebRequest -Exactly -Times 1

            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = '[{"ProductId":"alpha","Allowed":true},{"ProductId":"beta","Allowed":true}]'
                }
            }
            (Get-M365AdminSelfServicePurchaseSetting -Force -Raw)[0].Allowed | Should -BeTrue
            (Get-M365AdminSelfServicePurchaseSetting).Items[0].Allowed | Should -BeTrue
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/selfServicePurchasePolicy/products' -and
                    $Method -eq 'Get' -and $null -eq $Body
            }
        }

        It 'preserves an empty nested product list and gives JSON precedence over Raw' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = '{"Products":[],"Policy":null}'
                }
            }
            $typed = Get-M365AdminSelfServicePurchaseSetting
            ($typed.Products -is [array]) | Should -BeTrue
            $typed.Products.Count | Should -Be 0
            $json = Get-M365AdminSelfServicePurchaseSetting -Raw -RawJson
            $json | Should -BeOfType ([string])
            ConvertTo-Json -InputObject (ConvertFrom-Json -InputObject $json) -Compress | Should -BeExactly '{"Products":[],"Policy":null}'
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }

        It 'propagates a failed product request and retries on the next read' {
            Mock Invoke-WebRequest { throw 'Synthetic product failure' }
            { Get-M365AdminSelfServicePurchaseSetting } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            Get-M365Cache -CacheKey 'M365AdminSelfServicePurchaseSetting:Products' | Should -BeNullOrEmpty
            { Get-M365AdminSelfServicePurchaseSetting -RawJson } | Should -Throw '*Failed to retrieve M365 admin portal data*'
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
        }
    }
}
