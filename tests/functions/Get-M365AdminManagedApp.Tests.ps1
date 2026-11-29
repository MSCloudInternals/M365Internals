Describe 'Get-M365AdminManagedApp' {
    BeforeEach {
        $token = [securestring]::new()
        $token.AppendChar('x')
        $token.MakeReadOnly()

        Mock -ModuleName M365Internals Invoke-RestMethod {
            [pscustomobject]@{ count = 0; data = @(); skipToken = $null; totalRecords = 0; resultTruncated = 0 }
        }
    }

    It 'returns a typed inventory envelope from the documented delegated query' {
        $result = Get-M365AdminManagedApp -AccessToken $token

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.ManagedApp'
        $result.data.Count | Should -Be 0
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $query = ConvertFrom-Json -InputObject $Body -AsHashtable
            $Uri -eq 'https://api.powerplatform.com/resourcequery/resources/query?api-version=2024-10-01' -and
            $Method -eq 'Post' -and $ContentType -eq 'application/json' -and $Authentication -eq 'Bearer' -and
            $Token -is [securestring] -and $MaximumRedirection -eq 0 -and
            $query.TableName -eq 'PowerPlatformResources' -and $query.Clauses.Count -eq 3 -and
            $query.Clauses[0]['$type'] -eq 'where' -and $query.Clauses[0].FieldName -eq 'type' -and
            $query.Clauses[0].Operator -eq 'in~' -and $query.Clauses[0].Values[0] -ceq "'microsoft.powerapps/apps'" -and
            $query.Clauses[1]['$type'] -eq 'where' -and $query.Clauses[1].FieldName -eq 'properties.subType' -and
            $query.Clauses[1].Operator -eq '==' -and $query.Clauses[1].Values[0] -ceq "'microsoftApp'" -and
            $query.Clauses[2]['$type'] -eq 'orderby' -and $query.Clauses[2].FieldNamesAscDesc.name -eq 'asc' -and
            $query.Options.Top -eq 100 -and -not $query.Options.ContainsKey('SkipToken')
        }
    }

    It 'passes the opaque continuation in the options and preserves the JSON envelope' {
        $result = Get-M365AdminManagedApp -AccessToken $token -Top 25 -SkipToken 'synthetic-token' -RawJson | ConvertFrom-Json

        $result.count | Should -Be 0
        $result.data | Should -BeNullOrEmpty
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $query = ConvertFrom-Json -InputObject $Body -AsHashtable
            $query.Clauses[2]['$type'] -eq 'orderby' -and $query.Clauses[2].FieldNamesAscDesc.name -eq 'asc' -and
            $query.Options.Top -eq 25 -and $query.Options.SkipToken -ceq 'synthetic-token'
        }
    }
}
