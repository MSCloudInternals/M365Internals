Describe 'Get-M365PowerPlatformEnvironment' {
    BeforeEach {
        $accessToken = ConvertTo-SecureString 'synthetic-test-token' -AsPlainText -Force
        Mock -ModuleName M365Internals Invoke-RestMethod {
            '{"value":[{"id":"environment-1","displayName":"Inventory","geo":"unitedstates"}],"@odata.nextlink":"https://example.test/Next?cursor=A%2FB%2bC"}' |
                ConvertFrom-Json
        }
    }

    It 'makes one fixed bearer GET and preserves the typed envelope and opaque continuation' {
        $result = Get-M365PowerPlatformEnvironment -AccessToken $accessToken

        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365PowerPlatform.EnvironmentList'
        $result.PSObject.Properties.Name | Should -BeExactly @('value', '@odata.nextlink')
        $result.value.GetType().IsArray | Should -BeTrue
        $result.value.Count | Should -Be 1
        $result.value[0].id | Should -BeExactly 'environment-1'
        $result.value[0].displayName | Should -BeExactly 'Inventory'
        $result.'@odata.nextlink' | Should -BeExactly 'https://example.test/Next?cursor=A%2FB%2bC'

        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri.OriginalString -ceq 'https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01' -and
            $Method -eq 'Get' -and $Authentication -eq 'Bearer' -and $Token -eq $accessToken -and
            $MaximumRedirection -eq 0 -and $null -eq $WebSession -and $null -eq $Body
        }
    }

    It 'adds only the supplied paging arguments for <Query>' -ForEach @(
        @{ Paging = @{ Top = 0 }; Query = '&$top=0' }
        @{ Paging = @{ Skip = 0 }; Query = '&$skip=0' }
        @{ Paging = @{ Top = 10; Skip = 20 }; Query = '&$top=10&$skip=20' }
    ) {
        $null = Get-M365PowerPlatformEnvironment -AccessToken $accessToken @Paging

        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Uri.OriginalString -ceq ('https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01' + $Query)
        }
    }

    It 'retains response property casing and pagination metadata in raw and JSON modes' {
        $raw = Get-M365PowerPlatformEnvironment -AccessToken $accessToken -Raw
        $json = Get-M365PowerPlatformEnvironment -AccessToken $accessToken -RawJson | ConvertFrom-Json
        $raw.PSObject.TypeNames | Should -Not -Contain 'M365PowerPlatform.EnvironmentList'
        foreach ($result in $raw, $json) {
            $result.PSObject.Properties.Name | Should -BeExactly @('value', '@odata.nextlink')
            $result.value[0].PSObject.Properties.Name | Should -BeExactly @('id', 'displayName', 'geo')
            $result.'@odata.nextlink' | Should -BeExactly 'https://example.test/Next?cursor=A%2FB%2bC'
        }
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 2
    }

    It 'preserves an empty value array with no continuation' {
        Mock -ModuleName M365Internals Invoke-RestMethod { '{"value":[]}' | ConvertFrom-Json }

        $result = Get-M365PowerPlatformEnvironment -AccessToken $accessToken
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365PowerPlatform.EnvironmentList'
        $result.PSObject.Properties.Name | Should -BeExactly 'value'
        $result.value.GetType().IsArray | Should -BeTrue
        $result.value.Count | Should -Be 0
    }

    It 'rejects negative paging arguments before transport' {
        { Get-M365PowerPlatformEnvironment -AccessToken $accessToken -Top -1 } | Should -Throw
        { Get-M365PowerPlatformEnvironment -AccessToken $accessToken -Skip -1 } | Should -Throw
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 0
    }

    It 'reports HTTP <Status> without private details or a follow-up request' -ForEach @(
        @{ Status = 302 }
        @{ Status = 403 }
    ) {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            throw [System.Net.Http.HttpRequestException]::new(
                'Synthetic response with private details and Location https://example.test',
                $null,
                [System.Net.HttpStatusCode]$Status
            )
        }

        $failure = { Get-M365PowerPlatformEnvironment -AccessToken $accessToken -RawJson } |
            Should -Throw "Failed to list Power Platform environments.*HTTP $Status*" -PassThru
        $failure.Exception.Message | Should -Not -Match 'private details|example\.test'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $MaximumRedirection -eq 0
        }
    }
}
