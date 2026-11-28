Describe 'Purview portal replacement qualification' {
    It 'preserves identity and token cache on refresh and failure, and clears the cache on switch' {
        InModuleScope PurviewInternals {
            $alice, $bob, $reject = foreach ($account in @('alice', 'bob', 'reject')) {
                $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
                $session.Cookies.Add([Net.Cookie]::new('sccauth', $account, '/', 'purview.microsoft.com'))
                $session.Cookies.Add([Net.Cookie]::new('XSRF-TOKEN', 'fixture', '/', 'purview.microsoft.com'))
                $session
            }
            Mock Invoke-WebRequest { @{ Content = '' } }
            Mock Invoke-PurviewPortalRequest {
                $account = $WebSession.Cookies.GetCookies([uri]'https://purview.microsoft.com/')['sccauth'].Value
                if ($account -eq 'reject') { throw 'synthetic validation failure' }
                if ($Path -like '/api/Auth/getToken?*') { return @{ Token = $account } }
                @{ StatusCode = 200 }
            }
            Mock Get-PurviewJwtTokenDetail {
                @{ Username = "$AccessToken@example.test"; TenantId = '11111111-1111-1111-1111-111111111111' }
            }
            Mock Get-PurviewDeviceHealthPageHeader { @{} }
            Mock Invoke-PurviewRegisteredRoute {
                $account = $script:purviewPortalSession.Cookies.GetCookies([uri]'https://purview.microsoft.com/')['sccauth'].Value
                if ($account -notin @('alice', 'bob')) { throw 'unexpected active account' }
                [pscustomobject]@{ Count = @{'alice' = 1; 'bob' = 2}[$account] }
            }

            $null = Connect-PurviewPortal -WebSession $alice -ErrorAction Stop
            $script:purviewPortalConnection.Username | Should -Be 'alice@example.test'
            $script:purviewAccessTokenCache.Count | Should -Be 0
            $script:purviewAccessTokenCache['fixture'] = 'alice'
            (Get-PurviewDeviceHealth).Last30DayCount | Should -Be 1
            $revision = $script:purviewConnectionRevision

            $null = Update-PurviewConnectionSettings
            $script:purviewPortalConnection.Username | Should -Be 'alice@example.test'
            $script:purviewAccessTokenCache['fixture'] | Should -Be 'alice'
            [object]::ReferenceEquals($revision, $script:purviewConnectionRevision) | Should -BeTrue

            { Connect-PurviewPortal -WebSession $reject -ErrorAction Stop } | Should -Throw
            $script:purviewPortalConnection.Username | Should -Be 'alice@example.test'
            $script:purviewAccessTokenCache['fixture'] | Should -Be 'alice'
            [object]::ReferenceEquals($revision, $script:purviewConnectionRevision) | Should -BeTrue
            (Get-PurviewDeviceHealth).Last30DayCount | Should -Be 1

            $null = Connect-PurviewPortal -WebSession $bob -ErrorAction Stop
            $script:purviewPortalConnection.Username | Should -Be 'bob@example.test'
            $script:purviewAccessTokenCache.Count | Should -Be 0
            [object]::ReferenceEquals($revision, $script:purviewConnectionRevision) | Should -BeFalse
            $report = Get-PurviewDeviceHealth
            @($report.UpdatedLast1DayCount, $report.Last1DayCount, $report.Last3DayCount, $report.Last7DayCount, $report.Last30DayCount) |
                Should -Be @(2, 2, 2, 2, 2)
        }
    }
}
