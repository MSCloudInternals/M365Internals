Describe 'Get-M365AdminAppEnvironmentGroup' {
    BeforeEach {
        $accessToken = ConvertTo-SecureString 'synthetic-test-token' -AsPlainText -Force
        Mock -ModuleName M365Internals Invoke-RestMethod {
            [pscustomobject]@{ value = @(); '@odata.nextLink' = $null }
        }
    }

    It 'reads the first page from the fixed Power Platform service without a portal session' {
        $result = Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.AppEnvironmentGroup'
        $result.value.GetType().IsArray | Should -BeTrue
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            "$Uri" -eq 'https://api.powerplatform.com/environmentmanagement/environmentGroups?api-version=2024-10-01' -and
            $Authentication -eq 'Bearer' -and $Token -eq $accessToken -and $Method -eq 'Get' -and
            $MaximumRedirection -eq 0 -and $null -eq $WebSession
        }
    }

    It 'uses the documented group detail path' {
        $groupId = '11111111-2222-3333-4444-555555555555'
        $null = Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken -GroupId $groupId -Raw

        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            "$Uri" -eq "https://api.powerplatform.com/environmentmanagement/environmentGroups/${groupId}?api-version=2024-10-01"
        }
    }

    It 'preserves the opaque query in a same-endpoint next link' {
        $link = 'https://api.powerplatform.com/environmentmanagement/environmentGroups?api-version=2024-10-01&$skiptoken=synthetic%2Ftoken'
        $result = Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken -NextLink $link -RawJson | ConvertFrom-Json

        $result.value.Count | Should -Be 0
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri.OriginalString -ceq $link
        }
    }

    It 'rejects unauthorized next link <Link> before sending the bearer token' -TestCases @(
        @{ Link = 'https://example.test/environmentmanagement/environmentGroups' }
        @{ Link = 'http://api.powerplatform.com/environmentmanagement/environmentGroups' }
        @{ Link = 'https://api.powerplatform.com:444/environmentmanagement/environmentGroups' }
        @{ Link = 'https://api.powerplatform.com/environmentmanagement/environments' }
        @{ Link = 'https://user@api.powerplatform.com/environmentmanagement/environmentGroups' }
    ) {
        param($Link)

        { Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken -NextLink $Link } |
            Should -Throw '*NextLink must use HTTPS*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
    }
}
