InModuleScope M365Internals {
    Describe 'Test-M365PortalIdentity' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' }
            $script:identityFixturePrincipal = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
            $script:identityFixtureShellPrincipal = $script:identityFixturePrincipal
            $script:identityFixtureShellTenant = $script:m365PortalConnection.TenantId
            $script:identityFixtureShellUpn = 'fixture@example.test'
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ UserInfo = [pscustomobject]@{ ObjectId = $script:identityFixturePrincipal; UserPrincipalName = 'fixture@example.test' } }
            } -ParameterFilter { $Path -eq '/admin/api/users/currentUser' }
            Mock Invoke-M365PortalRequest {
                $client = @{ UID = $script:identityFixtureShellPrincipal; TID = $script:identityFixtureShellTenant; UPN = $script:identityFixtureShellUpn } | ConvertTo-Json -Compress
                [pscustomobject]@{ shellInfo = [pscustomobject]@{ navBarJson = (@{ ClientData = $client } | ConvertTo-Json -Compress) } }
            } -ParameterFilter { $Path -eq '/admin/api/coordinatedbootstrap/shellinfo' }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365PortalConnection = $null
        }

        It 'reports independent verdicts for <Scenario>' -ForEach @(
            @{ Scenario = 'matching evidence'; ExpectedAccount = 'Verified'; ExpectedTenant = 'Verified' }
            @{ Scenario = 'a different principal'; OtherAccount = $true; ExpectedAccount = 'Mismatch'; ExpectedTenant = 'Verified' }
            @{ Scenario = 'a conflicting UPN'; OtherUpn = $true; ExpectedAccount = 'Mismatch'; ExpectedTenant = 'Verified' }
            @{ Scenario = 'a different tenant'; OtherTenant = $true; ExpectedAccount = 'Verified'; ExpectedTenant = 'Mismatch' }
            @{ Scenario = 'a missing portal principal'; MissingAccount = $true; ExpectedAccount = 'Unknown'; ExpectedTenant = 'Verified' }
        ) {
            if ($OtherAccount) { $script:identityFixtureShellPrincipal = [guid]::NewGuid().ToString() }
            if ($OtherTenant) { $script:identityFixtureShellTenant = [guid]::NewGuid().ToString() }
            if ($OtherUpn) { $script:identityFixtureShellUpn = 'other@example.test' }
            if ($MissingAccount) { $script:identityFixturePrincipal = $null }

            $status = Test-M365PortalIdentity
            $status.Connected | Should -BeTrue
            $status.AccountVerification | Should -BeExactly $ExpectedAccount
            $status.ResourceTenantVerification | Should -BeExactly $ExpectedTenant
            ($status | ConvertTo-Json -Compress) | Should -Not -Match 'example.test|aaaaaa|bbbbbb'
            Should -Invoke Invoke-M365PortalRequest -Times 2 -Exactly -ParameterFilter {
                $SkipConnectionRefresh -and $SkipAutoHeal -and [object]::ReferenceEquals($WebSession, $script:m365PortalSession)
            }
        }

        It 'checks the independently expected IDs for <Scenario>' -ForEach @(
            @{ Scenario = 'matching expectations'; ExpectedAccount = 'Verified'; ExpectedTenant = 'Verified' }
            @{ Scenario = 'the wrong expected principal'; WrongPrincipal = $true; ExpectedAccount = 'Mismatch'; ExpectedTenant = 'Verified' }
            @{ Scenario = 'the wrong expected tenant'; WrongTenant = $true; ExpectedAccount = 'Verified'; ExpectedTenant = 'Mismatch' }
            @{ Scenario = 'missing account evidence'; MissingPrincipal = $true; ExpectedAccount = 'Unknown'; ExpectedTenant = 'Verified' }
        ) {
            $principal = if ($WrongPrincipal) { [guid]::NewGuid() } else { [guid]$script:identityFixturePrincipal }
            $tenant = if ($WrongTenant) { [guid]::NewGuid() } else { [guid]$script:identityFixtureShellTenant }
            if ($MissingPrincipal) { $script:identityFixturePrincipal = $null }

            $status = Test-M365PortalIdentity -ExpectedPrincipalId $principal -ExpectedTenantId $tenant
            $status.AccountVerification | Should -BeExactly $ExpectedAccount
            $status.ResourceTenantVerification | Should -BeExactly $ExpectedTenant
            $serialized = $status | ConvertTo-Json -Compress
            $serialized | Should -Not -Match ([regex]::Escape([string]$principal))
            $serialized | Should -Not -Match ([regex]::Escape([string]$tenant))
        }

        It 'discards evidence when the active session changes during the shell probe' {
            Mock Invoke-M365PortalRequest {
                $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
                [pscustomobject]@{ shellInfo = [pscustomobject]@{ navBarJson = '{}' } }
            } -ParameterFilter { $Path -eq '/admin/api/coordinatedbootstrap/shellinfo' }

            { Test-M365PortalIdentity } | Should -Throw '*connection changed during identity verification*'
        }

        It 'disregards an enclosing client variable when shell evidence is <Scenario>' -ForEach @(
            @{ Scenario = 'unavailable'; ThrowShell = $true }
            @{ Scenario = 'missing'; Navigation = '{}' }
            @{ Scenario = 'malformed'; Navigation = '{"ClientData":"not JSON"}' }
        ) {
            $script:identityFixtureShellResponse = $Navigation
            $script:identityFixtureThrowShell = $ThrowShell
            Mock Invoke-M365PortalRequest {
                if ($script:identityFixtureThrowShell) { throw 'Synthetic shell failure.' }
                [pscustomobject]@{ shellInfo = [pscustomobject]@{ navBarJson = $script:identityFixtureShellResponse } }
            } -ParameterFilter { $Path -eq '/admin/api/coordinatedbootstrap/shellinfo' }

            $previousClient = Get-Variable -Name client -Scope Global -ErrorAction SilentlyContinue
            $previousValue = $previousClient.Value
            try {
                $global:client = [pscustomobject]@{
                    UID = $script:identityFixtureShellPrincipal
                    TID = $script:identityFixtureShellTenant
                    UPN = $script:identityFixtureShellUpn
                }
                $status = Test-M365PortalIdentity -ExpectedPrincipalId $script:identityFixtureShellPrincipal -ExpectedTenantId $script:identityFixtureShellTenant
                $status.AccountVerification | Should -BeExactly 'Unknown'
                $status.ResourceTenantVerification | Should -BeExactly 'Unknown'
            }
            finally {
                if ($null -ne $previousClient) { $global:client = $previousValue }
                else { Remove-Variable -Name client -Scope Global }
            }
        }

        It 'rejects array-shaped <Part> evidence' -ForEach @(
            @{ Part = 'navigation' }
            @{ Part = 'client' }
        ) {
            $clientData = @{
                UID = $script:identityFixtureShellPrincipal
                TID = $script:identityFixtureShellTenant
                UPN = $script:identityFixtureShellUpn
            }
            $clientJson = if ($Part -eq 'client') {
                ConvertTo-Json -InputObject @($clientData) -Compress
            }
            else {
                ConvertTo-Json -InputObject $clientData -Compress
            }
            $navigation = @{ ClientData = $clientJson }
            $script:identityFixtureShellResponse = if ($Part -eq 'navigation') {
                ConvertTo-Json -InputObject @($navigation) -Compress
            }
            else {
                ConvertTo-Json -InputObject $navigation -Compress
            }
            Mock Invoke-M365PortalRequest {
                [pscustomobject]@{ shellInfo = [pscustomobject]@{ navBarJson = $script:identityFixtureShellResponse } }
            } -ParameterFilter { $Path -eq '/admin/api/coordinatedbootstrap/shellinfo' }

            $status = Test-M365PortalIdentity -ExpectedPrincipalId $script:identityFixtureShellPrincipal -ExpectedTenantId $script:identityFixtureShellTenant
            $status.AccountVerification | Should -BeExactly 'Unknown'
            $status.ResourceTenantVerification | Should -BeExactly 'Unknown'
        }
    }
}
