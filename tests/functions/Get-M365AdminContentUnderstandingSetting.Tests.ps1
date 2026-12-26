InModuleScope M365Internals {
    Describe 'Get-M365AdminContentUnderstandingSetting' {
        BeforeEach {
            Set-Variable -Name previousCache -Value $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ Enabled = $false; Scopes = @('example'); Limit = 0; Override = $null }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previousCache
        }

        It 'reads and refreshes the <Section> section' -ForEach @(
            @{ Section = 'AutoFill'; Resource = 'autofillsetting' }
            @{ Section = 'BillingSettings'; Resource = 'billingSettings' }
            @{ Section = 'ESignature'; Resource = 'esignaturesettings' }
            @{ Section = 'ImageTagging'; Resource = 'imagetaggingsetting' }
            @{ Section = 'Licensing'; Resource = 'licensing' }
            @{ Section = 'PlaybackTranscriptTranslation'; Resource = 'playbacktranscripttranslationsettings' }
            @{ Section = 'PowerAppsEnvironments'; Resource = 'powerAppsEnvironments' }
            @{ Section = 'Setting'; Resource = 'setting' }
            @{ Section = 'TaxonomyTagging'; Resource = 'taxonomytaggingsetting' }
        ) {
            $route = "/admin/api/contentunderstanding/$Resource"
            $typed = Get-M365AdminContentUnderstandingSetting -Name $Section
            $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.ContentUnderstandingSetting.$Section"
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.GenericResult'
            $typed.ItemName | Should -BeExactly $Section
            $typed.Category | Should -BeExactly 'Content understanding'
            $typed.Endpoint | Should -BeExactly $route

            $raw = Get-M365AdminContentUnderstandingSetting -Name $Section -Raw
            $json = Get-M365AdminContentUnderstandingSetting -Name $Section -RawJson
            $json | Should -BeOfType ([string])
            Get-M365AdminContentUnderstandingSetting -Name $Section -Raw -RawJson | Should -BeExactly $json
            $decoded = ConvertFrom-Json -InputObject $json
            $fields = 'Enabled', 'Scopes', 'Limit', 'Override'
            $projected = $typed | Select-Object -Property $fields
            foreach ($payload in $projected, $typed.RawData, $raw, $decoded) {
                ConvertTo-Json -InputObject $payload -Compress | Should -BeExactly '{"Enabled":false,"Scopes":["example"],"Limit":0,"Override":null}'
            }
            Get-M365Cache -CacheKey "M365AdminContentUnderstandingSetting:$Section" | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Enabled = $true } }
            (Get-M365AdminContentUnderstandingSetting -Name $Section -Force).Enabled | Should -BeTrue
            (Get-M365AdminContentUnderstandingSetting -Name $Section -Raw).Enabled | Should -BeTrue
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$route" -and $Method -eq 'Get' -and $null -eq $Body
            }
        }

        It 'rejects an unknown section before making a request' {
            { Get-M365AdminContentUnderstandingSetting -Name Unknown } | Should -Throw -ExceptionType ([System.Management.Automation.ParameterBindingException])
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 0
        }

        It 'retains metadata for no content and retries the uncached section' {
            Mock Invoke-M365PortalRequest {}
            $typed = Get-M365AdminContentUnderstandingSetting -Name Setting
            $typed.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.ContentUnderstandingSetting.Setting'
            $typed.PSObject.Properties.Name | Should -Contain 'RawData'
            ($null -eq $typed.RawData) | Should -BeTrue
            ($null -eq (Get-M365AdminContentUnderstandingSetting -Name Setting -Raw)) | Should -BeTrue
            ($null -eq (Get-M365AdminContentUnderstandingSetting -Name Setting -RawJson)) | Should -BeTrue
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3
        }
    }
}
