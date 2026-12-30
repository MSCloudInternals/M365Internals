InModuleScope M365Internals {
    Describe 'Get-M365Admin<Item> platform metadata' -ForEach @(
        @{ Item = 'HomeData'; Key = 'M365AdminHomeData'; Minutes = 15; Endpoint = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'; Label = 'home data' }
        @{ Item = 'ShellInfo'; Key = 'ShellInfo'; Minutes = 15; Endpoint = '/admin/api/coordinatedbootstrap/shellinfo'; Label = 'shell info' }
    ) {
        BeforeEach {
            $command = "Get-M365Admin$Item"
            $originalSession = $script:m365PortalSession
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $store = $script:m365CacheStore
            $prune = $script:m365CacheNextPruneAt
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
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
            $script:m365CacheStore = $store
            $script:m365CacheNextPruneAt = $prune
            $script:metadataRows = $null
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
            $entry = Get-M365Cache -CacheKey $Key
            ($entry.NotValidAfter - $entry.CachedAt).TotalMinutes | Should -Be $Minutes

            $script:metadataRows = @([pscustomobject]@{ Id = 77 })
            (& $command -Force -Raw -RawJson) | Should -BeExactly (ConvertTo-Json -InputObject $script:metadataRows)
            (& $command -Raw).Id | Should -Be 77
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                "$Uri" -ceq "https://admin.cloud.microsoft$Endpoint" -and $Headers['x-adminapp-request'] -eq '/homepage'
            }
        }

        It 'does not cache missing metadata and fetches the next response' {
            $script:metadataRows = $null
            (& $command -Force -RawJson) | Should -BeNullOrEmpty
            Get-M365Cache -CacheKey $Key | Should -BeNullOrEmpty
            $script:metadataRows = [pscustomobject]@{ Id = 7 }
            (& $command -Raw).Id | Should -Be 7
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
        }

        It 'refreshes expired data and retains the endpoint-specific failure' {
            $script:m365CacheStore[$Key] = @{ Value = 'old'; NotValidAfter = (Get-Date).ToUniversalTime().AddMinutes(-1) }
            Mock Invoke-WebRequest { throw 'fixture' }
            Mock Get-M365SafeFailureDetail { 'detail' }
            { & $command } | Should -Throw "Failed to retrieve M365 admin ${Label}: detail"
            Get-M365Cache -CacheKey $Key | Should -BeNullOrEmpty
        }
    }
}
