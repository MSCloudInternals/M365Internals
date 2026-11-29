Describe 'Get-M365AdminCopilotPromptAnalytics' {
    It 'passes the selected days and repeats fresh correlation GUIDs in the query and body' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        }

        $result = Get-M365AdminCopilotPromptAnalytics -Days 14 -Force -RawJson | ConvertFrom-Json

        $result.value.Count | Should -Be 0
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $matchesRoute = $Path -match '^/fd/SubstrateSearchService/api/v1/tenant/promptanalytics\?cvid=([0-9a-f-]{36})&logicalid=([0-9a-f-]{36})$'
            $matchesRoute -and $Body.Cvid -ceq $Matches[1] -and $Body.LogicalId -ceq $Matches[2] -and
            [guid]::Parse($Body.Cvid) -ne [guid]::Parse($Body.LogicalId) -and
            $Body.Window -eq 14 -and $Method -eq 'Post' -and $CacheKey -eq 'M365AdminCopilotPromptAnalytics:14' -and
            $Headers['x-adminapp-request'] -eq '/copilot/promptcatalog' -and $Force
        }
    }

    It 'defaults to the 28-day reporting window and adds the module type' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        }

        (Get-M365AdminCopilotPromptAnalytics).PSObject.TypeNames | Should -Contain 'M365Admin.CopilotPromptAnalytics'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Body.Window -eq 28 -and $CacheKey -eq 'M365AdminCopilotPromptAnalytics:28'
        }
    }
}
