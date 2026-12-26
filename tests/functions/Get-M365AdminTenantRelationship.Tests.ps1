InModuleScope M365Internals {
    Describe 'Get-M365AdminTenantRelationship' {
        BeforeEach {
            Set-Variable -Name previousCache -Value $script:m365CacheStore
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ Source = $Uri; Members = @('example'); NextLink = '/synthetic/page2' }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previousCache
        }

        It 'returns <View> directly and refreshes its cache entry' -ForEach @(
            @{ View = 'MultiTenantOrganization'; Resource = 'multiTenantOrganization' }
            @{ View = 'OrganizationRelationships'; Resource = 'orgRelationships' }
            @{ View = 'RemovedTenants'; Resource = 'multiTenantOrganization/removedTenants' }
            @{ View = 'Tenants'; Resource = 'multiTenantOrganization/tenants' }
            @{ View = 'UserSyncAppOutboundDetails'; Resource = 'userSyncApps/outboundDetails' }
        ) {
            $expectedUri = "https://admin.cloud.microsoft/admin/api/tenantRelationships/$Resource"
            $result = Get-M365AdminTenantRelationship -Name $View
            $raw = Get-M365AdminTenantRelationship -Name $View -Raw
            $json = Get-M365AdminTenantRelationship -Name $View -RawJson
            $json | Should -BeOfType ([string])
            $decoded = ConvertFrom-Json -InputObject $json
            foreach ($payload in $result, $raw, $decoded) {
                $payload.PSObject.Properties.Name | Should -BeExactly @('Source', 'Members', 'NextLink')
                $payload.Source | Should -BeExactly $expectedUri
                ($payload.Members -is [array]) | Should -BeTrue
                $payload.Members | Should -BeExactly @('example')
                $payload.NextLink | Should -BeExactly '/synthetic/page2'
            }
            (Get-M365Cache -CacheKey "M365AdminTenantRelationship:$View").Value.Source | Should -BeExactly $expectedUri
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Members = @('updated') } }
            (Get-M365AdminTenantRelationship -Name $View -Force).Members | Should -BeExactly @('updated')
            (Get-M365AdminTenantRelationship -Name $View -Raw).Members | Should -BeExactly @('updated')
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 2 -ParameterFilter {
                $Uri -ceq $expectedUri -and $Method -eq 'Get' -and $null -eq $Body
            }
        }

        It 'shares the default organization and three other cached views with the collaboration group' {
            $baseUri = 'https://admin.cloud.microsoft/admin/api/tenantRelationships'
            $organization = Get-M365AdminTenantRelationship
            $organization.Source | Should -BeExactly "$baseUri/multiTenantOrganization"
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 1

            $group = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration
            $raw = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration -Raw
            $json = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration -RawJson
            $json | Should -BeOfType ([string])
            $decoded = ConvertFrom-Json -InputObject $json
            $group.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.TenantRelationship.MultiTenantCollaboration'
            $raw.PSObject.TypeNames[0] | Should -BeExactly $group.PSObject.TypeNames[0]
            $sections = 'MultiTenantOrganization', 'Tenants', 'RemovedTenants', 'UserSyncAppOutboundDetails'
            foreach ($payload in $group, $raw, $decoded) {
                $payload.PSObject.Properties.Name | Should -BeExactly $sections
                $payload.MultiTenantOrganization.Source | Should -BeExactly $organization.Source
                $payload.Tenants.Source | Should -BeExactly "$baseUri/multiTenantOrganization/tenants"
                $payload.RemovedTenants.Source | Should -BeExactly "$baseUri/multiTenantOrganization/removedTenants"
                $payload.UserSyncAppOutboundDetails.Source | Should -BeExactly "$baseUri/userSyncApps/outboundDetails"
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 4

            Mock Invoke-M365PortalRequest { [pscustomobject]@{ Source = $Uri; Members = @('updated') } }
            $fresh = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration -Force
            foreach ($section in $sections) {
                $fresh.$section.Source | Should -BeExactly $group.$section.Source
                $fresh.$section.Members | Should -BeExactly @('updated')
                (Get-M365AdminTenantRelationship -Name $section).Members | Should -BeExactly @('updated')
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 8
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 8 -ParameterFilter {
                $Method -eq 'Get' -and $null -eq $Body
            }
        }

        It 'marks outbound sync unavailable without losing or refetching successful sections' {
            Mock Invoke-M365PortalRequest { throw 'Synthetic outbound failure' } -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/tenantRelationships/userSyncApps/outboundDetails'
            }
            $group = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 4
            $single = Get-M365AdminTenantRelationship -Name UserSyncAppOutboundDetails
            foreach ($failure in $group.UserSyncAppOutboundDetails, $single) {
                $failure.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
                $failure.Name | Should -BeExactly 'UserSyncAppOutboundDetails'
                $failure.DataBacked | Should -BeFalse
                $failure.Status | Should -BeExactly 'Unavailable'
                $failure.Reason | Should -BeExactly 'TenantSpecific'
            }

            $json = Get-M365AdminTenantRelationship -Name MultiTenantCollaboration -Raw -RawJson
            $json | Should -Not -Match 'Synthetic outbound failure'
            $decoded = ConvertFrom-Json -InputObject $json
            $decoded.UserSyncAppOutboundDetails.Status | Should -BeExactly 'Unavailable'
            foreach ($section in 'MultiTenantOrganization', 'Tenants', 'RemovedTenants') {
                $group.$section.Members | Should -BeExactly @('example')
                $decoded.$section.Source | Should -BeExactly $group.$section.Source
            }
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 6
            Should -Invoke Invoke-M365PortalRequest -Exactly -Times 3 -ParameterFilter {
                $Uri -ceq 'https://admin.cloud.microsoft/admin/api/tenantRelationships/userSyncApps/outboundDetails'
            }
        }
    }
}
