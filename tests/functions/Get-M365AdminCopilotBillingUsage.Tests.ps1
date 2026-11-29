Describe 'Get-M365AdminCopilotBillingUsage Cost management reads' {
    It 'routes <Name> to its Cost management endpoint' -TestCases @(
        @{ Name = 'Personas'; Path = '/admin/api/neptunelicensing/personas' }
        @{ Name = 'ModelPolicies'; Path = '/admin/api/neptunelicensing/modelpolicies' }
        @{ Name = 'ConsumptionSummary'; Path = '/admin/api/neptunelicensing/consumption/summary' }
    ) {
        param($Name, $Path)

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        }

        $result = Get-M365AdminCopilotBillingUsage -Name $Name -Force -RawJson | ConvertFrom-Json

        $result.value.GetType().IsArray | Should -BeTrue
        $result.value.Count | Should -Be 0
        $expectedPath = $Path
        $expectedCacheKey = "M365AdminCopilotBillingUsage:$Name"
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $Path -eq $expectedPath -and $CacheKey -eq $expectedCacheKey -and $Force
        }
    }
}
