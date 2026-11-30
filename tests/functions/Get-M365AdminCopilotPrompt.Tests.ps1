Describe 'Get-M365AdminCopilotPrompt' {
    It 'reads the published collection and adds a type to the default envelope' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Prompts = @([pscustomobject]@{ Title = 'Synthetic prompt' }) }
        }

        $result = Get-M365AdminCopilotPrompt -Force

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.CopilotPrompt'
        $result.Prompts.Count | Should -Be 1
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/fd/SubstrateSearchService/api/v1/tenant/adminprompts' -and
            $CacheKey -eq 'M365AdminCopilotPrompt:Published' -and $Force
        }
    }

    It 'preserves an empty Prompts array and other fields in RawJson' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Prompts = @(); AdditionalField = 'synthetic' }
        }

        $result = Get-M365AdminCopilotPrompt -RawJson | ConvertFrom-Json

        $result.Prompts.GetType().IsArray | Should -BeTrue
        $result.Prompts.Count | Should -Be 0
        $result.AdditionalField | Should -Be 'synthetic'
    }
}
