InModuleScope M365Internals {
    Describe 'Get-M365AdminTenantSetting ReportsPrivacyEnabled transport' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                throw 'Unexpected report privacy request.'
            }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $script:privacyJson
                }
            } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/tenant/isReportsPrivacyEnabled' -and
                $Method -eq 'Get' -and -not $Body
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365CacheStore = @{}
            $script:privacyJson = $null
        }

        It 'passes a missing flag through for validation without caching or inventing false' {
            $script:privacyJson = 'null'
            $value = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -Force -Raw
            ($null -eq $value) | Should -BeTrue
            $script:privacyJson = 'false'
            $next = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -Raw
            $next | Should -BeOfType [bool]
            $next | Should -BeFalse
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'preserves <Json> through the portal and cache' -ForEach @(
            @{ Json = 'true'; Array = $false }
            @{ Json = 'false'; Array = $false }
            @{ Json = '[true]'; Array = $true }
            @{ Json = '[false]'; Array = $true }
            @{ Json = '[]'; Array = $true }
        ) {
            $script:privacyJson = $Json
            $fresh = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -Force -Raw
            $warm = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -Raw
            $default = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled
            ($default -is [array]) | Should -Be $Array
            (ConvertTo-Json -InputObject $default -Compress) | Should -BeExactly $Json
            ($fresh -is [array]) | Should -Be $Array
            ($warm -is [array]) | Should -Be $Array
            (ConvertTo-Json -InputObject $fresh -Compress) | Should -BeExactly $Json
            (ConvertTo-Json -InputObject $warm -Compress) | Should -BeExactly $Json
            (Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -RawJson) -replace '\s', '' | Should -BeExactly $Json
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
        }
    }
}
