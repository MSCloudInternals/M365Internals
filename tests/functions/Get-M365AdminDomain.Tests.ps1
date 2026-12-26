Describe 'Get-M365AdminDomain' {
    It 'keeps Summary separate from the default List and preserves its response envelope' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Succeeded = $true; Message = $null; Data = [pscustomobject]@{} }
        }

        (Get-M365AdminDomain).Endpoint | Should -BeExactly '/admin/api/Domains/List'
        $summary = Get-M365AdminDomain -Summary -Force
        $summary.PSObject.TypeNames | Should -Contain 'M365Admin.Domain.Summary'
        $summary.Endpoint | Should -BeExactly '/admin/api/Domains/Summary'
        $summary.Succeeded | Should -BeTrue
        $summary.Data | Should -BeOfType ([pscustomobject])
        $summary.PSObject.Properties.Name | Should -Not -Contain 'DomainName'

        $raw = Get-M365AdminDomain -Summary -Raw
        $json = Get-M365AdminDomain -Summary -RawJson | ConvertFrom-Json
        foreach ($payload in $summary.RawData, $raw, $json) {
            $payload.PSObject.Properties.Name | Should -Be @('Succeeded', 'Message', 'Data')
            $payload.Message | Should -BeNullOrEmpty
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq '/admin/api/Domains/Summary' -and $Force -and
            $CacheKey -ceq 'M365AdminDomain:Summary:/admin/api/Domains/Summary'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $CacheKey -ceq 'M365AdminDomain:List:/admin/api/Domains/List' -and -not $Force
        }
    }

    It 'rejects domain-specific arguments for the tenant summary before reading' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {}
        { Get-M365AdminDomain -Summary -DomainName 'example.com' } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns a standardized unavailable result for dependency lookups that fail with a tenant-specific bad request' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 400 (Bad Request).'
        } -ParameterFilter {
            $Path -like '/admin/api/Domains/Dependencies*'
        }

        $result = Get-M365AdminDomain -Dependencies -DomainName 'contoso.com' -DependencyKind 2

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Name | Should -Be 'Dependencies'
        $result.Reason | Should -Be 'TenantSpecific'
        $result.DomainName | Should -Be 'contoso.com'
        $result.DependencyKind | Should -Be 2
    }

    It 'returns dependency unavailable results as JSON when RawJson is used' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 400 (Bad Request).'
        } -ParameterFilter {
            $Path -like '/admin/api/Domains/Dependencies*'
        }

        $result = Get-M365AdminDomain -Dependencies -DomainName 'contoso.com' -DependencyKind 4 -RawJson

        $result | Should -BeOfType ([string])
        $result | Should -Match '"Name"\s*:\s*"Dependencies"'
        $result | Should -Match '"DomainName"\s*:\s*"contoso.com"'
        $result | Should -Match '"DependencyKind"\s*:\s*4'
        $result | Should -Match '"Reason"\s*:\s*"TenantSpecific"'
    }
}
