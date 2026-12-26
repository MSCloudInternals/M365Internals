InModuleScope M365Internals {
    Describe 'Paged portal reads through the tenant cache' {
        BeforeEach {
            $previous = @{}
            $previous.Cache = $script:m365CacheStore
            $previous.Connection = $script:m365PortalConnection
            $previous.Session = $script:m365PortalSession
            $previous.Headers = $script:m365PortalHeaders
            $script:m365CacheStore = @{}
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'tenant-a' }
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }

            # Give every transport call a distinct response, including repeated requests.
            $server = @{ Revision = 0 }
            Mock Invoke-WebRequest {
                $server.Revision++
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = ConvertTo-Json -InputObject @{ Revision = $server.Revision }
                }
            }
        }

        AfterEach {
            $script:m365CacheStore = $previous.Cache
            $script:m365PortalConnection = $previous.Connection
            $script:m365PortalSession = $previous.Session
            $script:m365PortalHeaders = $previous.Headers
        }

        It 'replaces only the forced <View> cursor in the current tenant' -ForEach @(
            @{
                Getter = 'Get-M365AdminGroup'
                View = 'Groups'
                Cursor = 'PageToken'
                Route = '/admin/api/groups/GetGroups'
                Field = 'PageToken'
            }
            @{
                Getter = 'Get-M365AdminAgentTool'
                View = 'Registry'
                Cursor = 'ContinuationToken'
                Route = '/admin/api/agentssettings/agenttools/rows?type=Plugin&pageSize=500&continuationToken=Ab%2B%2F%3D'
                Field = $null
            }
            @{
                Getter = 'Get-M365AdminAgentTool'
                View = 'PendingRequests'
                Cursor = 'ContinuationToken'
                Route = '/admin/api/agentssettings/titles/requests/pending/list'
                Field = 'nextPageToken'
            }
        ) {
            $page = @{ Name = $View; $Cursor = 'Ab+/=' }
            $other = @{ Name = $View; $Cursor = 'ab+/=' }
            (& $Getter -Name $View).Revision | Should -Be 1
            (& $Getter @page).Revision | Should -Be 2
            (& $Getter @other).Revision | Should -Be 3
            (& $Getter @page -Raw).Revision | Should -Be 2
            Should -Invoke Invoke-WebRequest -Exactly -Times 3

            $script:m365PortalConnection.TenantId = 'tenant-b'
            (& $Getter @page).Revision | Should -Be 4
            $script:m365PortalConnection.TenantId = 'tenant-a'
            (& $Getter @page -Force -RawJson | ConvertFrom-Json).Revision | Should -Be 5
            (& $Getter @page).Revision | Should -Be 5
            (& $Getter @other -Raw).Revision | Should -Be 3
            (& $Getter -Name $View -Raw).Revision | Should -Be 1
            $script:m365PortalConnection.TenantId = 'tenant-b'
            (& $Getter @page -Raw).Revision | Should -Be 4

            Should -Invoke Invoke-WebRequest -Exactly -Times 5
            Should -Invoke Invoke-WebRequest -Exactly -Times 3 -ParameterFilter {
                $Uri.OriginalString -ceq "https://admin.cloud.microsoft$Route" -and
                (($Field -and $Method -eq 'Post' -and (ConvertFrom-Json $Body).$Field -ceq 'Ab+/=') -or
                 (-not $Field -and $Method -eq 'Get' -and $null -eq $Body))
            }
        }

        It 'keeps the same cursor independent across Registry and PendingRequests' {
            $cursor = 'shared-cursor'
            (Get-M365AdminAgentTool Registry -ContinuationToken $cursor).Revision | Should -Be 1
            (Get-M365AdminAgentTool PendingRequests -ContinuationToken $cursor).Revision | Should -Be 2
            (Get-M365AdminAgentTool PendingRequests -ContinuationToken $cursor -Force).Revision | Should -Be 3
            (Get-M365AdminAgentTool Registry -ContinuationToken $cursor).Revision | Should -Be 1
            (Get-M365AdminAgentTool PendingRequests -ContinuationToken $cursor).Revision | Should -Be 3
            Should -Invoke Invoke-WebRequest -Exactly -Times 3
        }

        It 'isolates <View> filters and offsets and reuses the refreshed page across output modes' -ForEach @(
            @{ View = 'MessageCenterMessages'; Route = '/admin/api/messagecenter' }
            @{ View = 'ServiceHealthActiveCM'; Route = '/admin/api/servicehealth/status/activeCM' }
        ) {
            $query = @{ Name = $View; Top = 10; Filter = "Label eq 'A'" }
            (Get-M365AdminHealth @query).Revision | Should -Be 1
            (Get-M365AdminHealth @query -Skip 0).Revision | Should -Be 2
            (Get-M365AdminHealth @query -Skip 10).Revision | Should -Be 3
            (Get-M365AdminHealth -Name $View -Top 10 -Skip 10 -Filter "Label eq 'a'").Revision | Should -Be 4
            (Get-M365AdminHealth -Name $View -Top 0 -Skip 10 -Filter "Label eq 'A'").Revision | Should -Be 5
            (Get-M365AdminHealth @query -Skip 10 -Raw).Revision | Should -Be 3
            Should -Invoke Invoke-WebRequest -Exactly -Times 5

            (Get-M365AdminHealth @query -Skip 10 -Force).Revision | Should -Be 6
            (Get-M365AdminHealth @query -Skip 10 -RawJson | ConvertFrom-Json).Revision | Should -Be 6
            (Get-M365AdminHealth @query -Skip 0).Revision | Should -Be 2
            (Get-M365AdminHealth @query).Revision | Should -Be 1
            (Get-M365AdminHealth -Name $View -Top 10 -Skip 10 -Filter "Label eq 'a'").Revision | Should -Be 4
            (Get-M365AdminHealth -Name $View -Top 0 -Skip 10 -Filter "Label eq 'A'").Revision | Should -Be 5
            Should -Invoke Invoke-WebRequest -Exactly -Times 6
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                $Method -eq 'Get' -and $null -eq $Body -and
                $Uri.OriginalString -ceq ('https://admin.cloud.microsoft' + $Route + '?$filter=Label%20eq%20%27A%27&$top=10&$skip=10')
            }
        }

        It 'refreshes a bounded <Getter> request without evicting other sizes or the default' -ForEach @(
            @{
                Getter = 'Get-M365AdminNeptuneCreditRequest'
                Options = @{ IncludeCount = $false }
                Size = 'Top'
                Route = '/admin/api/neptunelicensing/creditrequests?includeCount=false&top=25'
            }
            @{
                Getter = 'Get-M365AdminReportSetting'
                Options = @{ Name = 'OverviewMetrics' }
                Size = 'Limit'
                Route = '/admin/api/metrics/GetOverviewMetrics?limit=25'
            }
        ) {
            $small = @{ $Size = 10 }
            $large = @{ $Size = 25 }
            (& $Getter @Options).Revision | Should -Be 1
            (& $Getter @Options @small).Revision | Should -Be 2
            (& $Getter @Options @large).Revision | Should -Be 3
            (& $Getter @Options @large -Raw).Revision | Should -Be 3
            (& $Getter @Options @large -Force).Revision | Should -Be 4
            (& $Getter @Options @large -RawJson | ConvertFrom-Json).Revision | Should -Be 4
            (& $Getter @Options @small -Raw).Revision | Should -Be 2
            (& $Getter @Options -Raw).Revision | Should -Be 1
            Should -Invoke Invoke-WebRequest -Exactly -Times 4
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                $Method -eq 'Get' -and $Uri.OriginalString -ceq "https://admin.cloud.microsoft$Route"
            }
        }
    }

    Describe 'Uncached Power Platform pages' {
        BeforeEach {
            $accessToken = [securestring]::new()
            $accessToken.AppendChar('x')
            $accessToken.MakeReadOnly()
            Mock Invoke-RestMethod { throw 'Unexpected synthetic page request.' }
        }

        It 'round-trips the managed app cursor in the POST body with the original page size' {
            $cursor = 'Ab+/= %&?# "next"'
            Mock Invoke-RestMethod {
                [pscustomobject]@{ data = @('first'); skipToken = $cursor }
            } -ParameterFilter {
                $options = (ConvertFrom-Json $Body -AsHashtable).Options
                $Method -eq 'Post' -and $options.Top -eq 25 -and -not $options.ContainsKey('SkipToken')
            }
            Mock Invoke-RestMethod {
                [pscustomobject]@{ data = @('last'); skipToken = $null }
            } -ParameterFilter {
                $options = (ConvertFrom-Json $Body).Options
                $Method -eq 'Post' -and $options.Top -eq 25 -and $options.SkipToken -ceq $cursor
            }

            $first = Get-M365AdminManagedApp -AccessToken $accessToken -Top 25
            $first.skipToken | Should -BeExactly $cursor
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
            $last = Get-M365AdminManagedApp -AccessToken $accessToken -Top 25 -SkipToken $first.skipToken -RawJson | ConvertFrom-Json
            $last.data[0] | Should -BeExactly 'last'
            $last.skipToken | Should -BeNullOrEmpty
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
            Should -Invoke Invoke-RestMethod -Exactly -Times 2 -ParameterFilter {
                $Uri.OriginalString -ceq 'https://api.powerplatform.com/resourcequery/resources/query?api-version=2024-10-01'
            }
        }

        It 'follows the environment group link only on explicit handoff, even when it repeats' {
            $collection = 'https://api.powerplatform.com/environmentmanagement/environmentGroups?api-version=2024-10-01'
            $next = $collection + '&$skiptoken=Ab%2b%2F%3D'
            Mock Invoke-RestMethod {
                [pscustomobject]@{ value = @('first'); '@odata.nextLink' = $next }
            } -ParameterFilter { $Method -eq 'Get' -and $Uri.OriginalString -ceq $collection }
            Mock Invoke-RestMethod {
                [pscustomobject]@{ value = @('second'); '@odata.nextLink' = $next }
            } -ParameterFilter { $Method -eq 'Get' -and $Uri.OriginalString -ceq $next }

            $first = Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken
            $first.value[0] | Should -BeExactly 'first'
            $first.'@odata.nextLink' | Should -BeExactly $next
            Should -Invoke Invoke-RestMethod -Exactly -Times 1
            $second = Get-M365AdminAppEnvironmentGroup -AccessToken $accessToken -NextLink $first.'@odata.nextLink' -Raw
            $second.value[0] | Should -BeExactly 'second'
            $second.'@odata.nextLink' | Should -BeExactly $next
            Should -Invoke Invoke-RestMethod -Exactly -Times 2
        }

        It 'requests a fresh environment page for every explicit offset and leaves nextLink untouched' {
            $base = 'https://api.powerplatform.com/environmentmanagement/environments?api-version=2024-10-01&$top=5&$skip='
            Mock Invoke-RestMethod {
                [pscustomobject]@{ value = @($Uri.OriginalString); '@odata.nextlink' = 'opaque+/=' }
            }

            foreach ($offset in 0, 5, 0) {
                $page = Get-M365PowerPlatformEnvironment -AccessToken $accessToken -Top 5 -Skip $offset
                $page.value[0] | Should -BeExactly "$base$offset"
                $page.'@odata.nextlink' | Should -BeExactly 'opaque+/='
            }
            Should -Invoke Invoke-RestMethod -Exactly -Times 3
            Should -Invoke Invoke-RestMethod -Exactly -Times 2 -ParameterFilter {
                $Method -eq 'Get' -and $Uri.OriginalString -ceq "${base}0"
            }
        }
    }
}
