Describe 'Get-M365AdminMicrosoftEdgeSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/fd/OfficePolicyAdmin/v1.0/edge/policies' { [pscustomobject]@{ value = @('policy') } }
                '/fd/edgeenterpriseextensionsmanagement/api/featureManagement/profiles' { [pscustomobject]@{ value = @('profile') } }
                '/fd/edgeenterpriseextensionsmanagement/api/policies' { [pscustomobject]@{ value = @('extensionPolicy') } }
                '/fd/edgeenterpriseextensionsmanagement/api/extensions/extensionFeedback' { [pscustomobject]@{ value = @('feedback') } }
                default { throw "Unexpected path: $Path" }
            }
        }

        Mock -ModuleName M365Internals Get-M365AdminEdgeSiteList {
            [pscustomobject]@{ SiteLists = @('list') }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{
                '@odata.count' = 42
                value          = @([pscustomobject]@{ id = 'device-1' })
            }
        }
    }

    It 'keeps configuration categories out of the default and raw All results' {
        $typed = Get-M365AdminMicrosoftEdgeSetting
        $raw = Get-M365AdminMicrosoftEdgeSetting -Name All -Raw

        foreach ($bundle in $typed, $raw) {
            $bundle.PSObject.Properties.Name | Should -BeExactly @(
                'ConfigurationPolicies', 'DeviceCount', 'FeatureProfiles',
                'ExtensionPolicies', 'ExtensionFeedback', 'SiteLists'
            )
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -like '*/deviceManagement/configurationCategories*'
        }
    }

    It 'returns a device summary by default' {
        $result = Get-M365AdminMicrosoftEdgeSetting -Name DeviceCount

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.MicrosoftEdgeSetting.DeviceCount'
        $result.Count | Should -Be 42
        $result.RawSettings.'@odata.count' | Should -Be 42
    }

    It 'returns the raw graph payload for device counts when Raw is used' {
        $result = Get-M365AdminMicrosoftEdgeSetting -Name DeviceCount -Raw

        $result.'@odata.count' | Should -Be 42
        $result.value[0].id | Should -Be 'device-1'
    }

    It 'returns the raw graph payload as JSON when RawJson is used' {
        $result = Get-M365AdminMicrosoftEdgeSetting -Name DeviceCount -RawJson

        $result | Should -BeOfType ([string])
        $result | Should -Match '"@odata.count"\s*:\s*42'
        $result | Should -Match '"device-1"'
    }
}

InModuleScope M365Internals {
    Describe 'Get-M365AdminMicrosoftEdgeSetting ConfigurationCategories' {
        BeforeEach {
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365AdminRestMethod { throw 'Unexpected device inventory request.' }
            Mock Invoke-M365PortalRequest { throw 'Unexpected category request.' }
            Mock Invoke-M365PortalRequest {
                ConvertFrom-Json -InputObject $Json
            } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/fd/msgraph/beta/deviceManagement/configurationCategories' -and
                $Method -eq 'Get' -and $null -eq $Body
            }
        }

        AfterEach {
            $script:m365CacheStore = @{}
        }

        It 'preserves an unfiltered <Size>-category first page through cache and force' -ForEach @(
            @{ Size = 0; Json = '{"@odata.context":"synthetic-context","value":[]}' }
            @{ Size = 1; Json = '{"@odata.context":"synthetic-context","value":[{"id":"other"}]}' }
            @{
                Size = 2
                Json = '{"@odata.context":"synthetic-context","value":[{"id":"edge"},{"id":"other"}],"@odata.nextLink":"https://example.invalid/categories?$skiptoken=next%2Bpage"}'
            }
        ) {
            $typed = Get-M365AdminMicrosoftEdgeSetting -Name ConfigurationCategories
            $raw = Get-M365AdminMicrosoftEdgeSetting -Name ConfigurationCategories -Raw
            $decoded = Get-M365AdminMicrosoftEdgeSetting -Name ConfigurationCategories -RawJson | ConvertFrom-Json

            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.MicrosoftEdgeSetting.ConfigurationCategories'
            $typed.ItemName | Should -BeExactly 'ConfigurationCategories'
            $typed.Endpoint | Should -BeExactly '/fd/msgraph/beta/deviceManagement/configurationCategories'
            $fields = ($Json | ConvertFrom-Json).PSObject.Properties.Name
            $page = $typed | Select-Object -Property $fields
            foreach ($payload in $page, $typed.RawData, $raw, $decoded) {
                ($payload.value -is [array]) | Should -BeTrue
                $payload.value.Count | Should -Be $Size
                ConvertTo-Json -InputObject $payload -Depth 5 -Compress | Should -BeExactly $Json
            }

            Get-M365Cache -CacheKey 'M365AdminMicrosoftEdgeSetting:ConfigurationCategories' | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-M365PortalRequest -Times 1 -Exactly
            $null = Get-M365AdminMicrosoftEdgeSetting -Name ConfigurationCategories -Force
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly
            Should -Invoke Invoke-M365AdminRestMethod -Times 0 -Exactly
        }
    }
}
