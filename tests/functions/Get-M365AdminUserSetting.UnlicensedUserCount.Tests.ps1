InModuleScope M365Internals {
    Describe 'Get-M365AdminUserSetting UnlicensedUserCount transport' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                throw 'Unexpected unlicensed user count request.'
            }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $script:unlicensedUserCountJson
                }
            } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/Users/getunlicenseduserscount' -and
                $Method -eq 'Get' -and -not $Body
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365CacheStore = @{}
            $script:unlicensedUserCountJson = $null
        }

        It 'preserves bare integers through force, cache, typed output and raw output' {
            $script:unlicensedUserCountJson = '5'
            Get-M365AdminUserSetting -Name UnlicensedUserCount -RawJson | Should -BeExactly '5'

            $script:unlicensedUserCountJson = '0'
            Get-M365AdminUserSetting -Name UnlicensedUserCount -RawJson | Should -BeExactly '5'
            Get-M365AdminUserSetting -Name UnlicensedUserCount -Force -RawJson | Should -BeExactly '0'
            Get-M365AdminUserSetting -Name UnlicensedUserCount -RawJson | Should -BeExactly '0'

            $raw = Get-M365AdminUserSetting -Name UnlicensedUserCount -Raw
            $raw | Should -BeOfType ([long])
            $raw | Should -Be 0
            $typed = Get-M365AdminUserSetting -Name UnlicensedUserCount
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.UnlicensedUserCount'
            $typed.ItemName | Should -BeExactly 'UnlicensedUserCount'
            $typed.Endpoint | Should -BeExactly '/admin/api/Users/getunlicenseduserscount'
            $typed.Value | Should -BeOfType ([long])
            $typed.Value | Should -Be 0
            $typed.RawData | Should -BeOfType ([long])
            $typed.RawData | Should -Be 0
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'preserves a singleton array through transport and the warm cache' {
            $script:unlicensedUserCountJson = '[7]'
            $fresh = Get-M365AdminUserSetting -Name UnlicensedUserCount -Force
            $script:unlicensedUserCountJson = '0'
            $cached = Get-M365AdminUserSetting -Name UnlicensedUserCount
            foreach ($result in $fresh, $cached) {
                ($result.Value -is [array]) | Should -BeTrue
                ($result.RawData -is [array]) | Should -BeTrue
                $result.Value.Count | Should -Be 1
                $result.RawData.Count | Should -Be 1
                $result.Value[0] | Should -Be 7
                $result.RawData[0] | Should -Be 7
            }
            $json = Get-M365AdminUserSetting -Name UnlicensedUserCount -RawJson
            ($json -replace '\s', '') | Should -BeExactly '[7]'
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
        }
    }
}
