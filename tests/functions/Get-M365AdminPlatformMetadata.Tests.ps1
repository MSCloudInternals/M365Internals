InModuleScope M365Internals {
    Describe 'Get-M365Admin<Item> platform metadata' -ForEach @(
        @{ Item = 'HomeData'; Key = 'M365AdminHomeData'; Minutes = 5; Endpoint = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'; Label = 'home data' }
        @{ Item = 'ShellInfo'; Key = 'ShellInfo'; Minutes = 15; Endpoint = '/admin/api/coordinatedbootstrap/shellinfo'; Label = 'shell info' }
    ) {
        BeforeEach {
            $command = "Get-M365Admin$Item"
            $originalSession = $script:m365PortalSession
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:metadataEntry = $null
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Get-M365Cache { $script:metadataEntry }
            Mock Clear-M365Cache { $script:metadataEntry = $null }
            Mock Set-M365Cache {
                $script:metadataEntry = @{ Value = $Value; NotValidAfter = (Get-Date).AddMinutes($TTLMinutes) }
            }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Content    = ConvertTo-Json -InputObject $script:metadataRows
                    Headers    = @{ 'Content-Type' = 'application/json' }
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $originalSession
            $script:metadataEntry = $script:metadataRows = $null
        }

        It 'declares the typed wrapper, raw payload and JSON output' {
            $types = (Get-Command $command).OutputType
            $types.Name | Should -Contain "M365Admin.$Item"
            $types.Type | Should -Contain ([object])
            $types.Type | Should -Contain ([string])
        }

        It 'preserves <Size> rows across cold, cached and forced views' -ForEach @(
            @{ Size = 0 }
            @{ Size = 1 }
            @{ Size = 3 }
        ) {
            $script:metadataRows = @(for ($i = 0; $i -lt $Size; $i++) { [pscustomobject]@{ Id = $i } })
            $expected = ConvertTo-Json -InputObject $script:metadataRows
            (& $command -RawJson) | Should -BeExactly $expected
            Should -Invoke Invoke-WebRequest -Exactly -Times 1

            $wrapped = @(& $command)
            $wrapped.Count | Should -Be 1
            $wrapped[0].PSObject.TypeNames[0] | Should -BeExactly "M365Admin.$Item"
            $wrapped[0].ItemName | Should -BeExactly $Item
            $wrapped[0].Category | Should -BeExactly 'Platform metadata'
            $wrapped[0].Endpoint | Should -BeExactly $Endpoint
            $wrapped[0].RawData.Count | Should -Be $Size

            @(& $command -Raw).Count | Should -Be $Size
            (& $command -RawJson) | Should -BeExactly $expected
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
            Should -Invoke Clear-M365Cache -Exactly -Times 0

            (& $command -Force -Raw -RawJson) | Should -BeExactly $expected
            Should -Invoke Clear-M365Cache -Exactly -Times 1 -ParameterFilter { $CacheKey -eq $Key }
            Should -Invoke Set-M365Cache -Exactly -Times 2 -ParameterFilter { $CacheKey -eq $Key -and $TTLMinutes -eq $Minutes }
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                "$Uri" -ceq "https://admin.cloud.microsoft$Endpoint" -and $Headers['x-adminapp-request'] -eq '/homepage'
            }
        }

        It 'does not cache missing metadata and fetches the next response' {
            $script:metadataRows = $null
            (& $command -Force -RawJson) | Should -BeNullOrEmpty
            Should -Invoke Get-M365Cache -Exactly -Times 0
            Should -Invoke Set-M365Cache -Exactly -Times 0
            $script:metadataRows = [pscustomobject]@{ Id = 7 }
            (& $command -Raw).Id | Should -Be 7
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
        }

        It 'refreshes expired data and retains the endpoint-specific failure' {
            $script:metadataEntry = @{ Value = 'old'; NotValidAfter = (Get-Date).AddMinutes(-1) }
            Mock Invoke-WebRequest { throw 'fixture' }
            Mock Get-M365SafeFailureDetail { 'detail' }
            { & $command } | Should -Throw "Failed to retrieve M365 admin ${Label}: detail"
            Should -Invoke Set-M365Cache -Exactly -Times 0
        }
    }
}
