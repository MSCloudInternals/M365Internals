Describe '<Getter> Power Platform transport' -ForEach @(
    @{
        Getter = 'Get-M365AdminAppEnvironmentGroup'
        Arguments = @{ NextLink = 'https://api.powerplatform.com/environmentmanagement/environmentGroups?api-version=2024-10-01&$skiptoken=A%2FB%2bC' }
        ExpectedUri = 'https://api.powerplatform.com/environmentmanagement/environmentGroups?api-version=2024-10-01&$skiptoken=A%2FB%2bC'
        Verb = 'Get'
        Failure = 'Failed to retrieve Power Platform environment groups.'
    }
    @{
        Getter = 'Get-M365AdminManagedApp'
        Arguments = @{ Top = 25; SkipToken = 'A/B+C=="' }
        ExpectedUri = 'https://api.powerplatform.com/resourcequery/resources/query?api-version=2024-10-01'
        Verb = 'Post'
        Failure = 'Failed to retrieve Power Platform managed apps.'
    }
    @{
        Getter = 'Get-M365PowerPlatformEnvironment'
        Arguments = @{ Top = 10; Skip = 0 }
        ExpectedUri = 'https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01&$top=10&$skip=0'
        Verb = 'Get'
        Failure = 'Failed to list Power Platform environments.'
    }
    @{
        Getter = 'Get-M365PowerPlatformRuleBasedPolicy'
        Arguments = @{ EnvironmentGroupId = 'group:one'; IncludeRuleSetCounts = $false }
        ExpectedUri = 'https://api.powerplatform.com/governance/ruleBasedPolicies/environmentGroups/group%3Aone/assignments?includeRuleSetCounts=false&api-version=2024-10-01'
        Verb = 'Get'
        Failure = 'Failed to read Power Platform governance policies.'
    }
) {
    BeforeEach {
        $accessToken = [securestring]::new()
        $accessToken.AppendChar('x')
        $accessToken.MakeReadOnly()
    }

    It 'makes exactly one request with diagnostics disabled and reports only the safe failure' {
        Mock -ModuleName M365Internals Invoke-RestMethod {
            throw [System.Net.Http.HttpRequestException]::new(
                'Private response with Location https://example.test/private', $null, [System.Net.HttpStatusCode]::Forbidden
            )
        }

        $errorRecord = { & $Getter -AccessToken $accessToken @Arguments -Raw -Verbose -Debug } | Should -Throw -PassThru
        $errorRecord.Exception.Message | Should -BeExactly "$Failure HTTP 403 (Forbidden)."
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Exactly -Times 1 -ParameterFilter {
            $keys = @('Authentication', 'Debug', 'ErrorAction', 'MaximumRedirection', 'Method', 'Token', 'Uri', 'Verbose')
            if ($Verb -eq 'Post') {
                $keys += 'Body', 'ContentType'
                $query = ConvertFrom-Json -InputObject $Body -AsHashtable
                if ($ContentType -cne 'application/json' -or $Body -isnot [string] -or
                    $query.Count -ne 3 -or $query.TableName -cne 'PowerPlatformResources' -or
                    $query.Clauses.Count -ne 3 -or $query.Options.Count -ne 2 -or
                    $query.Options.Top -ne 25 -or $query.Options.SkipToken -cne 'A/B+C=="') {
                    return $false
                }
            }
            -not (Compare-Object $keys @($PesterBoundParameters.Keys)) -and
            $Uri.OriginalString -ceq $ExpectedUri -and $Method -eq $Verb -and
            $Authentication -eq 'Bearer' -and [object]::ReferenceEquals($Token, $accessToken) -and
            $MaximumRedirection -eq 0 -and $PesterBoundParameters.ErrorAction -eq 'Stop' -and
            -not $PesterBoundParameters.Debug -and -not $PesterBoundParameters.Verbose
        }
    }

    It 'preserves a top-level array of <Size> items for JSON and enumerates it for raw output' -ForEach @(
        @{ Size = 0; Items = @() }
        @{ Size = 1; Items = @('first') }
        @{ Size = 2; Items = @('first', 'second') }
    ) {
        Mock -ModuleName M365Internals Invoke-RestMethod { return ,$Items }

        $json = & $Getter -AccessToken $accessToken @Arguments -RawJson
        $json | Should -BeExactly (ConvertTo-Json -InputObject $Items)
        $raw = @(& $Getter -AccessToken $accessToken @Arguments -Raw)
        $raw.Count | Should -Be $Size
        $raw | Should -BeExactly $Items
    }

    It 'leaves a null response null even in JSON mode' {
        Mock -ModuleName M365Internals Invoke-RestMethod { return $null }

        $result = & $Getter -AccessToken $accessToken @Arguments -RawJson
        $null -eq $result | Should -BeTrue
    }
}
