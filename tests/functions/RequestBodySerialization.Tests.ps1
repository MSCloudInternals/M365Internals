InModuleScope M365Internals {
    Describe '<Wrapper> request body serialization' -ForEach @(
        @{ Wrapper = 'Invoke-M365AdminRestMethod'; Transport = 'Invoke-RestMethod' }
        @{ Wrapper = 'Invoke-M365PortalRequest'; Transport = 'Invoke-WebRequest' }
        @{ Wrapper = 'Invoke-M365AdminGraphRequest'; Transport = 'Invoke-RestMethod' }
    ) {
        BeforeEach {
            $previousSession = $script:m365PortalSession
            $previousHeaders = $script:m365PortalHeaders
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Get-M365AdminAccessToken { [pscustomobject]@{ TenantId = $null } }
            Mock Invoke-RestMethod { [pscustomobject]@{ ok = $true } }
            Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 204 } }

            $request = @{ Path = '/admin/api/test' }
            if ($Wrapper -eq 'Invoke-M365PortalRequest') {
                $request.SkipConnectionRefresh = $true
                $request.SkipAutoHeal = $true
            }
            elseif ($Wrapper -eq 'Invoke-M365AdminGraphRequest') {
                $request.AdminAppRequest = '/homepage'
            }
        }

        AfterEach {
            $script:m365PortalSession.Dispose()
            $script:m365PortalSession = $previousSession
            $script:m365PortalHeaders = $previousHeaders
        }

        It 'serializes <Case> as JSON for <Verb>' -ForEach @(
            @{ Case = 'an empty array'; Payload = @(); Expected = '[]'; Verb = 'Post' }
            @{ Case = 'a singleton array'; Payload = @('first'); Expected = '["first"]'; Verb = 'Put' }
            @{ Case = 'a two-element array'; Payload = @('first', 'second'); Expected = '["first","second"]'; Verb = 'Patch' }
            @{ Case = 'an object with a nested array'; Payload = @{ items = @('first') }; Expected = '{"items":["first"]}'; Verb = 'Post' }
            @{ Case = 'explicit null'; Payload = $null; Expected = 'null'; Verb = 'Delete' }
        ) {
            & $Wrapper @request -Method $Verb -Body $Payload | Out-Null

            Should -Invoke $Transport -Exactly -Times 1
            Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                $PesterBoundParameters.ContainsKey('Body') -and $Body -is [string] -and
                ($Body -replace '\s', '') -ceq $Expected -and
                $Method -eq $Verb -and $ContentType -eq 'application/json'
            }
        }

        It 'preserves nested request JSON beyond depth 20' {
            $payload = @{ Leaf = @('first') }
            for ($level = 0; $level -lt 25; $level++) {
                $payload = @{ Nested = $payload }
            }
            $expected = ConvertTo-Json -InputObject $payload -Depth 100 -Compress

            & $Wrapper @request -Method Post -Body $payload -WarningAction SilentlyContinue | Out-Null

            Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                ($Body -replace '\s', '') -ceq $expected
            }
        }

        It 'stops before transport when a JSON request would exceed depth 100' {
            $payload = @{ Leaf = 'first' }
            for ($level = 0; $level -lt 105; $level++) {
                $payload = @{ Nested = $payload }
            }

            { & $Wrapper @request -Method Post -Body $payload } | Should -Throw
            Should -Invoke $Transport -Exactly -Times 0
        }

        It 'omits the body and content type on a default GET' {
            & $Wrapper @request | Out-Null

            Should -Invoke $Transport -Exactly -Times 1
            Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                $Method -eq 'Get' -and -not $PesterBoundParameters.ContainsKey('Body') -and
                -not $PesterBoundParameters.ContainsKey('ContentType')
            }
        }

        It 'forwards a pre-serialized JSON string verbatim' {
            $payload = '[ "first" ]'
            & $Wrapper @request -Method Post -Body $payload | Out-Null

            Should -Invoke $Transport -Exactly -Times 1
            Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                $Body -is [string] -and $Body -ceq $payload -and $ContentType -eq 'application/json'
            }
        }

        It 'preserves the wrapper behavior for explicit <ExplicitType>' -ForEach @(
            @{ ExplicitType = 'application/json' }
            @{ ExplicitType = 'application/vnd.test+json' }
        ) {
            $payload = @('first')
            & $Wrapper @request -Method Post -Body $payload -ContentType $ExplicitType | Out-Null

            Should -Invoke $Transport -Exactly -Times 1
            Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                $ContentType -eq $ExplicitType -and $(if ($Wrapper -ne 'Invoke-M365PortalRequest') {
                    $Body -is [string] -and ($Body -replace '\s', '') -ceq '["first"]'
                }
                else {
                    [object]::ReferenceEquals($Body, $payload)
                })
            }
        }

        # The Graph wrapper serializes non-string inputs as JSON.
        if ($Wrapper -ne 'Invoke-M365AdminGraphRequest') {
            It 'forwards a non-JSON body intact with its explicit content type' {
                $payload = [byte[]]@(65, 66)
                & $Wrapper @request -Method Post -Body $payload -ContentType 'application/octet-stream' | Out-Null

                Should -Invoke $Transport -Exactly -Times 1
                Should -Invoke $Transport -Exactly -Times 1 -ParameterFilter {
                    [object]::ReferenceEquals($Body, $payload) -and $ContentType -eq 'application/octet-stream'
                }
            }
        }
    }
}
