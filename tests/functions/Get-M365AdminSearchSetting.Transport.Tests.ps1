InModuleScope M365Internals {
    Describe 'Get-M365AdminSearchSetting web transport' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Get-M365Cache {}
            Mock Clear-M365Cache {}
            Mock Set-M365Cache {}
            Mock Invoke-WebRequest {
                $script:searchWebRequest = @{} + $PesterBoundParameters
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = '{"Success":true}'
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:searchWebRequest = $null
        }

        It 'omits Body and ContentType from the NewsOptions GET' {
            (Get-M365AdminSearchSetting -Name NewsOptions -Force).Success | Should -BeTrue

            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $script:searchWebRequest.Uri | Should -BeExactly 'https://admin.cloud.microsoft/admin/api/searchadminapi/news/options/Bing'
            $script:searchWebRequest.Method | Should -Be 'Get'
            $script:searchWebRequest.ContainsKey('Body') | Should -BeFalse
            $script:searchWebRequest.ContainsKey('ContentType') | Should -BeFalse
        }

        It 'posts the FirstRunExperience JSON array in order' {
            (Get-M365AdminSearchSetting -Name FirstRunExperience -Force).Success | Should -BeTrue

            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $script:searchWebRequest.Uri | Should -BeExactly 'https://admin.cloud.microsoft/admin/api/searchadminapi/firstrunexperience/get'
            $script:searchWebRequest.Method | Should -Be 'Post'
            $script:searchWebRequest.ContentType | Should -BeExactly 'application/json'
            $payload = ConvertFrom-Json -InputObject $script:searchWebRequest.Body -NoEnumerate
            $expected = @(
                'SearchHomepageBannerFirstTime'
                'SearchHomepageBannerReturning'
                'SearchHomepageLearningFeedback'
                'SearchHomepageAnalyticsFirstTime'
                'SearchHomepageAnalyticsReturning'
            )
            ($payload -is [object[]]) | Should -BeTrue
            $payload.Count | Should -Be $expected.Count
            for ($index = 0; $index -lt $expected.Count; $index++) {
                $payload[$index] | Should -BeExactly $expected[$index]
            }
        }

        It 'posts the Qnas JSON object for <ServiceType>/<Filter>' -TestCases @(
            @{ Options = @{}; ServiceType = 'Bing'; Filter = 'Published' }
            @{ Options = @{ QnasServiceType = 'SharePoint'; QnasFilter = 'Draft' }; ServiceType = 'SharePoint'; Filter = 'Draft' }
        ) {
            param($Options, $ServiceType, $Filter)

            (Get-M365AdminSearchSetting -Name Qnas -Force @Options).Success | Should -BeTrue

            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $script:searchWebRequest.Uri | Should -BeExactly 'https://admin.cloud.microsoft/admin/api/searchadminapi/Qnas'
            $script:searchWebRequest.Method | Should -Be 'Post'
            $script:searchWebRequest.ContentType | Should -BeExactly 'application/json'
            $payload = ConvertFrom-Json -InputObject $script:searchWebRequest.Body -AsHashtable -NoEnumerate
            $payload | Should -BeOfType [System.Collections.IDictionary]
            $payload.Keys.Count | Should -Be 2
            $payload['ServiceType'] | Should -BeExactly $ServiceType
            $payload['Filter'] | Should -BeExactly $Filter
        }
    }
}
