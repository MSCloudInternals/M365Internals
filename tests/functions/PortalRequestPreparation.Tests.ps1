InModuleScope M365Internals {
    Describe 'Portal request preparation' {
        BeforeEach {
            $previousSession = $script:m365PortalSession
            $previousHeaders = $script:m365PortalHeaders
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{ AjaxSessionKey = 'stored'; Accept = 'stored' }
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-RestMethod { $Headers }
            Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 204; Headers = $Headers } }
        }

        AfterEach {
            $script:m365PortalSession.Dispose()
            $script:m365PortalSession = $previousSession
            $script:m365PortalHeaders = $previousHeaders
        }

        It 'preserves escaped paths and applies mixed-case overrides for <Command>' -ForEach @(
            @{ Command = 'Invoke-M365PortalRequest'; Transport = 'Invoke-WebRequest'; Options = @{ RawResponse = $true } }
            @{ Command = 'Invoke-M365AdminRestMethod'; Transport = 'Invoke-RestMethod'; Options = @{} }
        ) {
            $caller = @{ aCcEpT = 'caller' }
            foreach ($path in 'admin/%2F?q=+%23%26', '/admin/%2F?q=+%23%26') {
                $result = & $Command -Path $path -Headers $caller @Options
                $sent = if ($Options.RawResponse) { $result.Headers } else { $result }
                $sent.Count | Should -Be 2
                $sent['ACCEPT'] | Should -BeExactly 'caller'
                $sent.AjaxSessionKey | Should -BeExactly 'stored'
                $sent.Clear()
            }
            Should -Invoke $Transport -Exactly -Times 2 -ParameterFilter {
                ([uri]$Uri).OriginalString -ceq 'https://admin.cloud.microsoft/admin/%2F?q=+%23%26'
            }
            $script:m365PortalHeaders.Accept | Should -BeExactly 'stored'
            $caller.Count | Should -Be 1
        }

        It 'keeps alternate REST session headers isolated from caller overrides and the active session' {
            $alternate = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $defaults = @{ Accept = 'alternate'; 'x-portal-routekey' = 'alternate' }
            Mock Set-M365PortalConnectionSettings { $defaults }
            try {
                $sent = Invoke-M365AdminRestMethod -Path '/test' -WebSession $alternate -Headers @{ ACCEPT = 'caller' }
                $sent.Count | Should -Be 2
                $sent.Accept | Should -BeExactly 'caller'
                $sent['x-portal-routekey'] | Should -BeExactly 'alternate'
                $defaults.Accept | Should -BeExactly 'alternate'
                Should -Invoke Set-M365PortalConnectionSettings -Exactly -Times 1 -ParameterFilter {
                    $RequestHeadersOnly -and $WebSession -eq $alternate
                }
                Should -Invoke Update-M365PortalConnectionSettings -Times 0
            }
            finally { $alternate.Dispose() }
        }

        It 'uses only the supplied <Case> validation map and caller headers' -ForEach @(
            @{ Case = 'empty'; Candidate = @{}; Expected = $null }
            @{ Case = 'populated'; Candidate = @{ Accept = 'candidate'; AjaxSessionKey = 'candidate' }; Expected = 'candidate' }
        ) {
            $sent = (Invoke-M365PortalRequest -Path '/test' -ValidationHeaders $Candidate -Headers @{ ACCEPT = 'caller' } -RawResponse).Headers
            $sent.Accept | Should -BeExactly 'caller'
            $sent.AjaxSessionKey | Should -BeExactly $Expected
            $Candidate.Accept | Should -BeExactly $Expected
        }

        It 'rebuilds headers from the refreshed map on the one recovery attempt' {
            $attempts = [Collections.Generic.List[object]]::new()
            Mock Invoke-M365PortalPostLandingBootstrap { $script:m365PortalHeaders = @{ AjaxSessionKey = 'fresh' } }
            Mock Invoke-WebRequest {
                $attempts.Add($Headers)
                if ($attempts.Count -eq 1) { throw 'Unauthorized' }
                [pscustomobject]@{ StatusCode = 204 }
            }
            Invoke-M365PortalRequest -Path '/test' -Headers @{ Accept = 'caller' }
            $attempts.AjaxSessionKey | Should -Be @('stored', 'fresh')
            $attempts.Accept | Should -Be @('caller', 'caller')
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 1
        }

        It 'applies Graph caller headers after context, anchor and authorization' {
            Mock Get-M365AdminAccessToken { @{ TenantId = 'fixture'; Token = 'fixture' } }
            $caller = @{ AUTHORIZATION = 'caller'; 'X-AnchorMailbox' = 'caller'; 'X-MS-MAC-TARGET-APP' = 'caller' }
            $sent = Invoke-M365AdminGraphRequest -Path '/beta/me' -AdminAppRequest '/brandcenter/sub' -IncludeAuthorizationHeader -Headers $caller
            foreach ($key in $caller.Keys) { $sent[$key] | Should -BeExactly 'caller' }
            $sent['x-adminapp-request'] | Should -BeExactly '/brandcenter/sub'
            $sent.Accept | Should -BeExactly 'application/json;odata=minimalmetadata, text/plain, */*'
            $sent.AjaxSessionKey | Should -BeExactly 'stored'
            $caller.Count | Should -Be 3
            $script:m365PortalHeaders.Count | Should -Be 2
        }

        It 'overrides BrandCenter targeting for the broker without changing the context map' {
            $contextMap = Get-M365PortalContextHeaders -Context BrandCenter
            Mock Get-M365PortalContextHeaders { $contextMap }
            Mock Get-M365Cache {}
            Mock Set-M365Cache {}
            Mock Get-M365JwtTokenMetadata {}
            Mock Invoke-RestMethod { 'fixture' }
            $null = Get-M365AdminAccessToken -TokenType GraphAT -AdminAppRequest '/brandcenter/sub'
            Should -Invoke Invoke-RestMethod -Exactly -Times 1 -ParameterFilter {
                $Headers['x-adminapp-request'] -ceq '/brandcenter/sub' -and $Headers['x-ms-mac-target-app'] -ceq 'MAC' -and
                $Headers.Referer -ceq 'https://admin.cloud.microsoft/' -and $Headers.AjaxSessionKey -ceq 'stored' -and
                $Headers.Accept -ceq 'application/json;odata=minimalmetadata, text/plain, */*'
            }
            $contextMap['x-ms-mac-target-app'] | Should -BeExactly 'SPO'
            $script:m365PortalHeaders.Count | Should -Be 2
        }
    }
}
