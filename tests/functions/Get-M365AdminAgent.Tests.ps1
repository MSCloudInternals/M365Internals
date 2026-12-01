Describe 'Get-M365AdminAgent' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/fd/addins/api/v2/settings?keys=IsTenantEligibleForEntireOrgEmail,AreFirstPartyAppsAllowed,AreThirdPartyAppsAllowed,AreLOBAppsAllowed,AreMicrosoftCertified3PAppsAllowed,MetaOSCopilotExtensibilitySettings' {
                    [pscustomobject]@{
                        settings = [pscustomobject]@{
                            isTenantEligibleForEntireOrgEmail = $true
                        }
                    }
                }
                '/fd/addins/api/apps/insight?workload=SharedAgent&entraScopes=EntraAgentBlueprintSP,EntraAgentPVA,EntraAgentIdentity' {
                    [pscustomobject]@{
                        data = 'insights'
                    }
                }
                '/admin/api/agentusers/metrics/agents/risky?maxCount=0' {
                    [pscustomobject]@{
                        totalRiskyAgentCount = 2
                    }
                }
                '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared&limit=200&creatorId=none' {
                    [pscustomobject]@{
                        value = @([pscustomobject]@{ id = 'agent-1' })
                    }
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }
    }

    It 'reads the first soft-deleted agent page with the native scopes and sort' {
        $expectedPath = '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=50&status=softdeleted&sortBy=LastUpdatedDate&sortOrder=Desc'
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ totalCount = 0; value = @() }
        } -ParameterFilter { $Path -eq $expectedPath }

        $result = Get-M365AdminAgent -Name DeletedAgents -Force -RawJson | ConvertFrom-Json

        $result.totalCount | Should -Be 0
        $result.value.Count | Should -Be 0
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq $expectedPath -and $CacheKey -eq 'M365AdminAgent:DeletedAgents' -and
            $Headers['x-adminapp-request'] -eq '/agents/deleted-agents' -and $Force
        }
    }

    Context 'ExceptionsPreview' {
        BeforeAll {
            $expectedPath = '/fd/addins/api/agents?workloads=SharedAgent&scopes=Shared%2CPublic%2CTenant&limit=1&hasExceptions=true'
            $fixturePath = Join-Path $PSScriptRoot '../fixtures/agent-exceptions-preview/empty.json'
            $preview = Get-Content -LiteralPath $fixturePath -Raw | ConvertFrom-Json
        }

        BeforeEach {
            Mock -ModuleName M365Internals Get-M365AdminPortalData { $preview } -ParameterFilter {
                $Path -ceq $expectedPath
            }
        }

        It 'preserves the preview envelope with <Mode> output' -ForEach @(
            @{ Mode = 'default'; Options = @{}; ExpectForce = $false }
            @{ Mode = 'Raw'; Options = @{ Raw = $true }; ExpectForce = $false }
            @{ Mode = 'RawJson and Force'; Options = @{ RawJson = $true; Force = $true }; ExpectForce = $true }
        ) {
            $result = Get-M365AdminAgent -Name ExceptionsPreview @Options
            if ($Options.RawJson) {
                $result | Should -BeOfType ([string])
                $result = ConvertFrom-Json -InputObject $result
            }

            $result.apps.GetType().IsArray | Should -BeTrue
            $result.apps.Count | Should -Be 0
            $result.external3PAgents.GetType().IsArray | Should -BeTrue
            $result.external3PAgents.Count | Should -Be 0
            ConvertTo-Json -InputObject $result -Compress | Should -BeExactly (ConvertTo-Json -InputObject $preview -Compress)
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Path -ceq $expectedPath -and $CacheKey -eq 'M365AdminAgent:ExceptionsPreview' -and
                $Method -eq 'Get' -and $null -eq $Headers -and $null -eq $Body -and
                [bool]$Force -eq $ExpectForce
            }
        }
    }

    It 'keeps the default aggregate limited to the established views' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ value = @() }
        } -ParameterFilter { $Path -ceq '/fd/addins/api/actionableApps?workloads=MetaOS%2CSharedAgent&limit=200' }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ settings = [pscustomobject]@{} }
        } -ParameterFilter { $Path -ceq '/fd/addins/api/v2/settings?keys=MetaOSCopilotExtensibilitySettings,AreFirstPartyAppsAllowed,AreThirdPartyAppsAllowed,AreLOBAppsAllowed,AdminRoles,AllowOrgWideSharing' }

        $result = Get-M365AdminAgent

        ($result.PSObject.Properties.Name -join ',') | Should -BeExactly 'Registry,MapFrontier,Requests,Catalog'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -like '/admin/api/agenticapps/*'
        }
    }

    It 'returns a friendly registry view by default' {
        $result = Get-M365AdminAgent -Name Registry

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.Agent.Registry'
        $result.Settings.settings.isTenantEligibleForEntireOrgEmail | Should -Be $true
        $result.RiskyAgents.totalRiskyAgentCount | Should -Be 2
        $result.Agents.value[0].id | Should -Be 'agent-1'
    }

    It 'returns the underlying registry payload bundle when Raw is used' {
        $result = Get-M365AdminAgent -Name Registry -Raw

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.Agent.Registry.Raw'
        $result.SharedSettings.settings.isTenantEligibleForEntireOrgEmail | Should -Be $true
        $result.RiskyAgents.totalRiskyAgentCount | Should -Be 2
        $result.Agents.value[0].id | Should -Be 'agent-1'
    }

    It 'returns the registry raw payload bundle as JSON when RawJson is used' {
        $result = Get-M365AdminAgent -Name Registry -RawJson

        $result | Should -BeOfType ([string])
        $result | Should -Match '"SharedSettings"'
        $result | Should -Match '"totalRiskyAgentCount"\s*:\s*2'
        $result | Should -Match '"agent-1"'
    }

    It 'reads Shadow AI inventory on explicit selection and keeps a single record in the RawJson array' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Name = 'Synthetic Agent' }
        } -ParameterFilter { $Path -eq '/admin/api/agenticapps/getShadowAgents' }

        $json = Get-M365AdminAgent -Name ShadowAgents -Force -RawJson
        $result = ConvertFrom-Json -InputObject $json -NoEnumerate

        $result.GetType().IsArray | Should -BeTrue
        $result.Count | Should -Be 1
        $result[0].Name | Should -Be 'Synthetic Agent'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/agenticapps/getShadowAgents' -and
            $CacheKey -eq 'M365AdminAgent:ShadowAgents' -and $Force
        }
    }

    It 'returns an empty Shadow AI inventory as an empty RawJson array' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {} -ParameterFilter {
            $Path -eq '/admin/api/agenticapps/getShadowAgents'
        }

        Get-M365AdminAgent -Name ShadowAgents -RawJson | Should -Be '[]'
    }
}
