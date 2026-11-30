Describe 'Neptune licensing reads' {
    It 'returns the configuration-plan envelope with its collection intact' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @([pscustomobject]@{ id = 'plan-1' }) }
        }

        $result = Get-M365AdminNeptuneConfigurationPlan -RawJson -Force | ConvertFrom-Json

        $result.value | Should -HaveCount 1
        $result.value[0].id | Should -Be 'plan-1'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/neptunelicensing/configurationplans' -and $Method -eq 'Get' -and $Force
        }
    }

    It 'encodes supplied filters and preserves the response count independently of the item array' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @([pscustomobject]@{ id = 'request-1' }); count = 8 }
        }

        $result = Get-M365AdminNeptuneCreditRequest -IncludeCount -Service 'Service A&B' -States 'a,b' -Top 1

        $result.value | Should -HaveCount 1
        $result.value[0].id | Should -Be 'request-1'
        $result.count | Should -Be 8
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.NeptuneCreditRequest'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/neptunelicensing/creditrequests?includeCount=true&service=Service%20A%26B&states=a%2Cb&top=1' -and
            $Method -eq 'Get'
        }
    }

    It 'omits unbound filters and preserves an empty value array without a count' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        }

        $result = Get-M365AdminNeptuneCreditRequest -Raw

        $result.value | Should -HaveCount 0
        $result.PSObject.Properties.Name | Should -Not -Contain 'count'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/neptunelicensing/creditrequests'
        }
    }

    It 'sends explicit false and keeps cache keys distinct for filters that differ only in case' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @(); requestPath = $Path; observedCacheKey = $CacheKey }
        }

        $upper = Get-M365AdminNeptuneCreditRequest -IncludeCount:$false -Service 'A'
        $lower = Get-M365AdminNeptuneCreditRequest -IncludeCount:$false -Service 'a'

        $upper.requestPath | Should -BeExactly '/admin/api/neptunelicensing/creditrequests?includeCount=false&service=A'
        $lower.requestPath | Should -BeExactly '/admin/api/neptunelicensing/creditrequests?includeCount=false&service=a'
        $upper.observedCacheKey | Should -Not -Be $lower.observedCacheKey
    }

    It 'rejects invalid filters before making a request' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {}

        { Get-M365AdminNeptuneCreditRequest -Top 0 } | Should -Throw
        { Get-M365AdminNeptuneCreditRequest -States ' ' } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }
}
