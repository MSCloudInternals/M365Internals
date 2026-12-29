Describe 'Get-M365AdminVivaSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{ Context = $Context } }
        Mock -ModuleName M365Internals Get-M365AdminTenantAccountSkus { [pscustomobject]@{ Sku = 'test' } }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/admin/api/viva/modules' { 'one', 'two' }
                '/admin/api/viva/roles' { $false }
                '/admin/api/viva/glint/lookupClient' { $null }
                '/admin/api/tenant/accountSkus' { 'direct' }
            }
        }
    }

    It 'uses Viva headers for the three sections and the shared tenant read for bundled SKUs' {
        $result = Get-M365AdminVivaSetting -Force

        $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.VivaSetting'
        $result.Modules | Should -BeExactly @('one', 'two')
        $result.Roles | Should -BeFalse
        $result.AccountSkus.Sku | Should -BeExactly 'test'
        $missing = $result.GlintClient
        $missing.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.UnavailableResult'
        $missing.Name | Should -BeExactly 'GlintClient'
        $missing.Reason | Should -BeExactly 'TenantSpecific'
        $missing.Description | Should -BeExactly 'The Viva endpoint returned no data for this setting in the current tenant.'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Headers.Context -ceq 'Viva' -and $Force -and (
                ($Path -ceq '/admin/api/viva/modules' -and $CacheKey -ceq 'M365AdminVivaSetting:Modules') -or
                ($Path -ceq '/admin/api/viva/roles' -and $CacheKey -ceq 'M365AdminVivaSetting:Roles') -or
                ($Path -ceq '/admin/api/viva/glint/lookupClient' -and $CacheKey -ceq 'M365AdminVivaSetting:GlintClient')
            )
        }
        Should -Invoke Get-M365AdminTenantAccountSkus -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/tenant/accountSkus' -and $Force -and -not $Raw
        }
    }

    It 'reads standalone SKUs directly without Viva headers' {
        Get-M365AdminVivaSetting -Name AccountSkus -Raw | Should -BeExactly 'direct'

        Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 0
        Should -Invoke Get-M365AdminTenantAccountSkus -ModuleName M365Internals -Times 0
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/tenant/accountSkus' -and $CacheKey -ceq 'M365AdminVivaSetting:AccountSkus' -and
            $null -eq $Headers -and -not $Force
        }
    }

    It 'serializes multiple modules as a JSON array' {
        $json = Get-M365AdminVivaSetting -Name Modules -RawJson
        $json | Should -BeExactly (ConvertTo-Json -InputObject @('one', 'two'))
    }
}
