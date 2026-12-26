Describe 'Get-M365AdminCompanySetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/admin/api/tenant/datalocationandcommitments' {
                    [pscustomobject]@{ PrimaryLocation = 'EUR' }
                }
                '/admin/api/tenant/localdatalocation' {
                    [pscustomobject]@{ Locations = @('EUR') }
                }
                default {
                    [pscustomobject]@{
                        Path = $Path
                        Enabled = $true
                    }
                }
            }
        }
    }

    It 'keeps SharePoint reads out of the <Selection> company bundle' -ForEach @(
        @{ Selection = 'default'; Arguments = @{} }
        @{ Selection = 'All'; Arguments = @{ Name = 'All' } }
    ) {
        $result = Get-M365AdminCompanySetting @Arguments

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.CompanySetting'
        $result.Theme.PSObject.TypeNames | Should -Contain 'M365Admin.CompanySetting.Theme'
        $result.DataLocation.PSObject.TypeNames | Should -Contain 'M365Admin.CompanySetting.DataLocation'
        $result.KeyboardShortcuts.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.AvailableItems | Should -BeExactly @(
            'Theme', 'Tile', 'HelpDesk', 'Profile', 'ReleaseTrack', 'SendFromAddress',
            'SupportIntegration', 'DataLocation', 'KeyboardShortcuts'
        )
        $result.RawData.PSObject.Properties.Name | Should -BeExactly $result.AvailableItems
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 9 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -ParameterFilter { $Path -like '/_api/SPO*' }
    }

    It 'reads <Selector> once per typed, raw and JSON view' -ForEach @(
        @{
            Selector = 'SharePointSiteCreationSources'
            ExpectedPath = '/_api/SPO.Tenant/GetSPOSiteCreationSources'
            Payload = [pscustomobject]@{
                value = @([pscustomobject]@{
                    Id = '00000000-0000-0000-0000-000000000001'
                    Name = 'Example'
                    DisplayName = 'Example source'
                })
            }
        }
        @{
            Selector = 'SharePointInternalTenantSettings'
            ExpectedPath = '/_api/SPOInternalUseOnly.Tenant?$select=DefaultSharingLinkType,DefaultLinkPermission,MajorVersionLimit,ExpireVersionsAfterDays'
            Payload = [pscustomobject]@{
                DefaultSharingLinkType = 2
                DefaultLinkPermission = 1
                MajorVersionLimit = 500
                ExpireVersionsAfterDays = 0
            }
        }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $Payload }

        $typed = Get-M365AdminCompanySetting -Name $Selector -Force
        $raw = Get-M365AdminCompanySetting -Name $Selector -Raw
        $json = Get-M365AdminCompanySetting -Name $Selector -RawJson

        $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.CompanySetting.$Selector"
        $typed.Category | Should -BeExactly 'Company settings'
        $typed.ItemName | Should -BeExactly $Selector
        $typed.Endpoint | Should -BeExactly $ExpectedPath
        $expectedJson = ConvertTo-Json -InputObject $Payload -Depth 30
        ConvertTo-Json -InputObject $typed.RawData -Depth 30 | Should -BeExactly $expectedJson
        ConvertTo-Json -InputObject $raw -Depth 30 | Should -BeExactly $expectedJson
        $json | Should -BeExactly $expectedJson
        if ($Selector -eq 'SharePointSiteCreationSources') {
            ($typed.value -is [array]) | Should -BeTrue
            $typed.value.Count | Should -Be 1
            $typed.value[0].DisplayName | Should -BeExactly 'Example source'
        }
        else {
            $typed.DefaultSharingLinkType | Should -Be 2
            $typed.DefaultLinkPermission | Should -Be 1
            $typed.MajorVersionLimit | Should -Be 500
            $typed.ExpireVersionsAfterDays | Should -Be 0
        }

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Path -ceq $ExpectedPath -and $CacheKey -ceq "M365AdminCompanySetting:$Selector" -and
            (-not $Method -or $Method -eq 'Get') -and $null -eq $Headers
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force }
    }

    It 'excludes the read-only SharePoint selectors from the company setter' {
        $attributes = (Get-Command Set-M365AdminCompanySetting).Parameters['Name'].Attributes
        $names = ($attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }).ValidValues
        $names | Should -Contain 'Profile'
        $names | Should -Not -Contain 'SharePointSiteCreationSources'
        $names | Should -Not -Contain 'SharePointInternalTenantSettings'
    }

    It 'uses the canonical profile name and cache key when the alias returns null' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $null }

        $result = Get-M365AdminCompanySetting -Name OrganizationInformation -Force

        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $result.Name | Should -BeExactly 'Profile'
        $result.Reason | Should -BeExactly 'TenantSpecific'
        $result.Description | Should -BeExactly 'The portal did not return a settings payload for this company setting in the current tenant.'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/Settings/company/profile' -and $CacheKey -ceq 'M365AdminCompanySetting:Profile' -and
            $Force -and $null -eq $Headers
        }
    }

    It 'keeps a false payload in the typed and raw profile views' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $false }

        $result = Get-M365AdminCompanySetting -Name Profile
        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.CompanySetting.Profile'
        $result.Value | Should -BeFalse
        Get-M365AdminCompanySetting -Name Profile -Raw | Should -BeFalse
        Get-M365AdminCompanySetting -Name Profile -RawJson | Should -BeExactly 'false'
    }

    It 'normalizes organization information to the profile contract' {
        $result = Get-M365AdminCompanySetting -Name OrganizationInformation

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.CompanySetting.Profile'
        $result.ItemName | Should -Be 'Profile'
        $result.Endpoint | Should -Be '/admin/api/Settings/company/profile'
    }
}