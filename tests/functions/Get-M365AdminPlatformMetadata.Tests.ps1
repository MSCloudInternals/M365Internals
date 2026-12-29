InModuleScope M365Internals {
    Describe 'Get-M365Admin<Item> platform metadata' -ForEach @(
        @{ Item = 'HomeData'; Key = 'M365AdminHomeData'; Minutes = 5; Endpoint = '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage'; Label = 'home data' }
        @{ Item = 'ShellInfo'; Key = 'ShellInfo'; Minutes = 15; Endpoint = '/admin/api/coordinatedbootstrap/shellinfo'; Label = 'shell info' }
    ) {
        BeforeEach {
            $command = "Get-M365Admin$Item"
            $script:metadataEntry = $null
            Mock Update-M365PortalConnectionSettings {}
            Mock Get-M365PortalContextHeaders { @{ fixture = 'homepage' } }
            Mock Get-M365Cache { $script:metadataEntry }
            Mock Clear-M365Cache { $script:metadataEntry = $null }
            Mock Set-M365Cache {
                $script:metadataEntry = @{ Value = $Value; NotValidAfter = (Get-Date).AddMinutes($TTLMinutes) }
            }
            Mock Invoke-M365PortalRequest { ,$script:metadataRows }
        }

        AfterEach {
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
            $cold = @(& $command)
            $cold.Count | Should -Be 1
            $cold[0].PSObject.TypeNames[0] | Should -BeExactly "M365Admin.$Item"
            $cold[0].ItemName | Should -BeExactly $Item
            $cold[0].Category | Should -BeExactly 'Platform metadata'
            $cold[0].Endpoint | Should -BeExactly $Endpoint
            $cold[0].RawData.Count | Should -Be $Size
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            @(& $command -Raw).Count | Should -Be $Size
            (& $command -RawJson) | Should -BeExactly $expected
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1
            Should -Invoke Clear-M365Cache -Exactly -Times 0

            (& $command -Force -RawJson) | Should -BeExactly $expected
            Should -Invoke Clear-M365Cache -Exactly -Times 1 -ParameterFilter { $CacheKey -eq $Key }
            Should -Invoke Get-M365PortalContextHeaders -Exactly -Times 2 -ParameterFilter { $Context -eq 'Homepage' }
            Should -Invoke Set-M365Cache -Exactly -Times 2 -ParameterFilter { $CacheKey -eq $Key -and $TTLMinutes -eq $Minutes }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter { $Path -eq $Endpoint -and $Headers.fixture -eq 'homepage' }
        }

        It 'does not cache missing metadata and fetches the next response' {
            $script:metadataRows = $null
            (& $command -Force -RawJson) | Should -BeNullOrEmpty
            Should -Invoke Get-M365Cache -Exactly -Times 0
            Should -Invoke Set-M365Cache -Exactly -Times 0
            $script:metadataRows = [pscustomobject]@{ Id = 7 }
            (& $command -Raw).Id | Should -Be 7
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
        }

        It 'refreshes expired data and retains the endpoint-specific failure' {
            $script:metadataEntry = @{ Value = 'old'; NotValidAfter = (Get-Date).AddMinutes(-1) }
            Mock Invoke-M365PortalRequest { throw 'fixture' }
            Mock Get-M365SafeFailureDetail { 'detail' }
            { & $command } | Should -Throw "Failed to retrieve M365 admin ${Label}: detail"
            Should -Invoke Set-M365Cache -Exactly -Times 0
        }
    }
}
