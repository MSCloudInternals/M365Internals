Describe 'XDR portal replacement qualification' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../XDRInternals/XDRInternals.psm1" -Force
    }
    BeforeEach {
        & (Get-Module XDRInternals) { $script:XdrCacheStore = @{} }
        Mock Invoke-WebRequest -ModuleName XDRInternals {
            $account = $WebSession.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value
            if ($account -eq 'alice') {
                $WebSession.Cookies.Add([Net.Cookie]::new('XSRF-TOKEN', 'alice-refreshed', '/', 'security.microsoft.com'))
            }
        }
        Mock Invoke-RestMethod -ModuleName XDRInternals {
            if ([uri]$Uri -ne [uri]'https://security.microsoft.com/apiproxy/mtp/huntingService/schema') {
                throw 'Unexpected fixture request'
            }
            $account = $WebSession.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value
            if ($account -eq 'reject') { throw 'Rejected session cannot read' }
            @{ Tables = @($account) }
        }
        $null = Set-XdrConnectionSettings -SccAuth alice -Xsrf alice-xsrf -TenantId 'fixture-one'
    }

    It 'initializes the active cookie and caches the first read' {
        (& (Get-Module XDRInternals) { $script:session.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value }) |
            Should -Be 'alice'
        (& (Get-Module XDRInternals) { Get-XdrCache -CacheKey XdrAdvancedHuntingTableSchema }) | Should -BeNullOrEmpty
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        Should -Invoke Invoke-RestMethod -ModuleName XDRInternals -Exactly -Times 1
    }

    It 'keeps the active account, tenant routing, and read cache when the XSRF token refreshes' {
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        & (Get-Module XDRInternals) {
            Clear-XdrCache -CacheKey XsrfToken
            Update-XdrConnectionSettings
            $script:session.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value | Should -Be 'alice'
            (Get-XdrCache -CacheKey XsrfToken).Value | Should -Be 'alice-refreshed'
        }
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        Should -Invoke Invoke-RestMethod -ModuleName XDRInternals -Exactly -Times 1
        & (Get-Module XDRInternals) {
            $script:headers['x-tid'] | Should -Be 'fixture-one'
            $script:headers['tenant-id'] | Should -Be 'fixture-one'
        }
    }

    It 'preserves the active cookie and usable read after rejected replacement' {
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        { Set-XdrConnectionSettings -SccAuth reject -TenantId 'fixture-one' -ErrorAction Stop } |
            Should -Throw '*Failed to obtain XSRF-TOKEN*'
        $cookie = & (Get-Module XDRInternals) {
            $script:session.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value
        }
        $cached = Get-XdrAdvancedHuntingTableSchema
        $fresh = try { Get-XdrAdvancedHuntingTableSchema -Force -ErrorAction Stop } catch { 'read-failed' }
        "$cookie,$cached,$fresh" | Should -Be 'alice,alice,alice'
    }

    It 'reads only the new account after a successful same-tenant switch' {
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        $null = Set-XdrConnectionSettings -SccAuth bob -Xsrf bob-xsrf -TenantId 'fixture-one'
        $cookie = & (Get-Module XDRInternals) {
            $script:session.Cookies.GetCookies([uri]'https://security.microsoft.com/')['sccauth'].Value
        }
        $cachedOrFresh = Get-XdrAdvancedHuntingTableSchema
        $fresh = Get-XdrAdvancedHuntingTableSchema -Force -ErrorAction Stop
        "$cookie,$cachedOrFresh,$fresh" | Should -Be 'bob,bob,bob'
    }

    It 'uses a different cache partition when the tenant changes' {
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'alice'
        $null = Set-XdrConnectionSettings -SccAuth bob -Xsrf bob-xsrf -TenantId 'fixture-two'
        Get-XdrAdvancedHuntingTableSchema | Should -Be 'bob'
        Should -Invoke Invoke-RestMethod -ModuleName XDRInternals -Exactly -Times 2
    }
}
