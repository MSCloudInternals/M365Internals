Describe 'Get-M365AdminCopilotCreditCost' {
    It 'uses the calculator route and amount-specific cache and returns the original response fields' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ costInUSD = 42; currency = 'USD' }
        }

        $result = Get-M365AdminCopilotCreditCost -AiCredit 1000 -Force -RawJson | ConvertFrom-Json

        $result.costInUSD | Should -Be 42
        $result.currency | Should -Be 'USD'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/neptunelicensing/aicost/converttocost' -and $Method -eq 'Post' -and
            $Body.aiCredit -eq 1000 -and $CacheKey -eq 'M365AdminCopilotCreditCost:1000' -and
            $Headers['x-adminapp-request'] -eq '/copilot/costmanagement/overview' -and $Force
        }
    }

    It 'accepts zero and rejects negative credit counts' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { [pscustomobject]@{ costInUSD = 0 } }

        (Get-M365AdminCopilotCreditCost -AiCredit 0).costInUSD | Should -Be 0
        { Get-M365AdminCopilotCreditCost -AiCredit -1 } | Should -Throw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Body.aiCredit -eq 0
        }
    }
}
