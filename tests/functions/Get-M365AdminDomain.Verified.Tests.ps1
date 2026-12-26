InModuleScope M365Internals {
    Describe 'Get-M365AdminDomain Verified transport' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                throw 'Unexpected verified domains request.'
            }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $script:verifiedDomainsJson
                }
            } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/Domains/Verified' -and
                $Method -eq 'Get' -and -not $Body
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365CacheStore = @{}
            $script:verifiedDomainsJson = $null
        }

        It 'preserves a <Size>-item JSON array on fresh and cached reads' -ForEach @(
            @{ Size = 0; Json = '[]' }
            @{ Size = 1; Json = '[{"Name":"one.example"}]' }
            @{ Size = 2; Json = '[{"Name":"one.example"},{"Name":"two.example"}]' }
        ) {
            $script:verifiedDomainsJson = $Json
            $fresh = Get-M365AdminDomain -Verified -Force -RawJson
            $cached = Get-M365AdminDomain -Verified -RawJson
            $typed = Get-M365AdminDomain -Verified
            $raw = @(Get-M365AdminDomain -Verified -Raw)

            $decoded = ConvertFrom-Json -InputObject $fresh -NoEnumerate
            ($decoded -is [array]) | Should -BeTrue
            $decoded.Count | Should -Be $Size
            $cached | Should -BeExactly $fresh
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.Domain.Verified'
            ($typed.RawData -is [array]) | Should -BeTrue
            $typed.RawData.Count | Should -Be $Size
            ($typed.Items -is [array]) | Should -BeTrue
            $typed.Items.Count | Should -Be $Size
            $typed.PSObject.Properties.Name | Should -Not -Contain 'ItemsData'
            $raw.Count | Should -Be $Size
            for ($index = 0; $index -lt $Size; $index++) {
                $typed.Items[$index].Name | Should -BeExactly $decoded[$index].Name
                $typed.RawData[$index].Name | Should -BeExactly $decoded[$index].Name
                $raw[$index].Name | Should -BeExactly $decoded[$index].Name
            }
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
        }

        It 'preserves object fields and genuine metadata collisions without adding Items' {
            $script:verifiedDomainsJson = '{"DomainName":"one.example","ItemsData":"original"}'
            $typed = Get-M365AdminDomain -Verified -Force

            $typed.PSObject.Properties.Name | Should -Not -Contain 'Items'
            $typed.DomainNameData | Should -BeExactly 'one.example'
            $typed.ItemsData | Should -BeExactly 'original'
            $typed.RawData.DomainName | Should -BeExactly 'one.example'
        }

        It 'refreshes Verified without changing the default or explicit List cache' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = '{"ListMarker":"legacy"}'
                }
            } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/Domains/List' -and $Method -eq 'Get'
            }

            (Get-M365AdminDomain).ListMarker | Should -BeExactly 'legacy'
            $script:verifiedDomainsJson = '[]'
            Get-M365AdminDomain -Verified -RawJson | Should -BeExactly '[]'
            $script:verifiedDomainsJson = '[{"Name":"one.example"}]'
            Get-M365AdminDomain -Verified -RawJson | Should -BeExactly '[]'
            $fresh = Get-M365AdminDomain -Verified -Force -RawJson
            $fresh | Should -Match '^\['
            Get-M365AdminDomain -Verified -RawJson | Should -BeExactly $fresh
            (Get-M365AdminDomain -List).ListMarker | Should -BeExactly 'legacy'
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter { $Uri -clike '*/Domains/Verified' }
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -clike '*/Domains/List' }
        }
    }
}
