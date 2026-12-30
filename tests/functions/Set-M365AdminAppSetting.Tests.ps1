Describe 'Set-M365AdminAppSetting' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{
                Enabled  = $false
                Existing = 'KeepMe'
            }
        }

        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod {
            [pscustomobject]@{ Success = $true }
        }

        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Clear-M365Cache { }
    }

    It 'posts a merged payload to the resolved endpoint' {
        Set-M365AdminAppSetting -Name OfficeScripts -Settings @{
            Enabled = $true
            Added   = 'NewValue'
        } -Confirm:$false | Out-Null

        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/officescripts'
        }

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/officescripts' -and
            $Method -eq 'Post' -and
            $Body.Enabled -eq $true -and
            $Body.Existing -eq 'KeepMe' -and
            $Body.Added -eq 'NewValue'
        }

        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-1234'
        }
    }

    It 'posts user-owned app settings to the updated userownedapps endpoint' {
        Set-M365AdminAppSetting -Name UserOwnedAppsAndServices -Settings @{
            Enabled = $true
            Added   = 'NewValue'
        } -Confirm:$false | Out-Null

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/userownedapps' -and
            $Method -eq 'Post' -and
            $Body.Enabled -eq $true -and
            $Body.Existing -eq 'KeepMe' -and
            $Body.Added -eq 'NewValue'
        }
    }

    It 'previews enabling OfficeScripts without writing, clearing cache or reading back with PassThru' {
        Mock -ModuleName M365Internals Get-M365AdminAppSetting { throw 'Unexpected readback' }

        $result = Set-M365AdminAppSetting -Name OfficeScripts -Settings @{ Enabled = $true } -PassThru -WhatIf -ErrorAction Stop

        $result | Should -BeNullOrEmpty
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/officescripts'
        }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Get-M365AdminAppSetting -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns refreshed settings when PassThru is used' {
        Mock -ModuleName M365Internals Get-M365AdminAppSetting {
            [pscustomobject]@{ Enabled = $true }
        }

        $result = Set-M365AdminAppSetting -Name Bookings -Settings @{ Enabled = $true } -PassThru -Confirm:$false

        $result.Enabled | Should -Be $true
        Should -Invoke Get-M365AdminAppSetting -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force.IsPresent }
    }

    It 'supports the new app-settings Planner surface' {
        Set-M365AdminAppSetting -Name Planner -Settings @{ Enabled = $true } -Confirm:$false | Out-Null

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/planner' -and
            $Method -eq 'Post'
        }
    }

    It 'throws when the current payload is unavailable' {
        $unavailableResult = [pscustomobject]@{
            Name        = 'Bookings'
            Description = 'Endpoint unavailable'
        }
        $unavailableResult.PSObject.TypeNames.Insert(0, 'M365Admin.UnavailableResult')

        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline { $unavailableResult }

        {
            Set-M365AdminAppSetting -Name Bookings -Settings @{ Enabled = $true } -Confirm:$false
        } | Should -Throw "Cannot update unavailable settings payload 'Bookings'. Endpoint unavailable"

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
    }
}

Describe 'Read-only app settings' {
    It 'rejects <Name> at parameter binding before any baseline or write' -ForEach @(
        @{ Name = 'Briefing' }
        @{ Name = 'Microsoft365Groups' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline { throw 'Unexpected baseline' }
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Unexpected write' }

        { Set-M365AdminAppSetting -Name $Name -Settings @{ Synthetic = 1 } -Confirm:$false } |
            Should -Throw -ErrorId 'ParameterArgumentValidationError,Set-M365AdminAppSetting'
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
    }
}

Describe 'Settings write baseline transport' {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Get-M365PortalTenantId { 'tenant-1234' }
        Mock -ModuleName M365Internals Get-M365Cache {
            [pscustomobject]@{
                NotValidAfter = (Get-Date).ToUniversalTime().AddMinutes(15)
                Value = $script:cachedSettings
            }
        }
        Mock -ModuleName M365Internals Set-M365Cache {}
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { [pscustomobject]@{ Success = $true } }

        InModuleScope M365Internals {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        }
        $script:cachedSettings = [pscustomobject]@{ Enabled = $false; Existing = 'stale' }
    }

    AfterEach {
        InModuleScope M365Internals { $script:m365PortalSession = $null }
    }

    It 'merges the fresh response even when the caller has modified a cached raw object' {
        Mock -ModuleName M365Internals Invoke-WebRequest {
            [pscustomobject]@{
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'application/json' }
                Content = '{"Enabled":false,"Existing":"fresh","Nested":{"Keep":true}}'
            }
        }
        $raw = Get-M365AdminAppSetting -Name Bookings -Raw
        $raw.Existing = 'caller edit'

        Set-M365AdminAppSetting -Name Bookings -Settings @{ Enabled = $true } -Confirm:$false | Out-Null

        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Method -eq 'Get' }
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Body.Enabled -and $Body.Existing -eq 'fresh' -and $Body.Nested.Keep
        }
    }

    It 'wraps a fresh Store boolean in a writable body and overlays the requested settings' {
        Mock -ModuleName M365Internals Invoke-WebRequest {
            [pscustomobject]@{
                StatusCode = 200
                Headers = @{ 'Content-Type' = 'application/json' }
                Content = 'true'
            }
        }

        Set-M365AdminAppSetting -Name Store -Settings @{ Enabled = $false } -Confirm:$false | Out-Null

        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Method -eq 'Get' }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/settings/apps/store' -and $Method -eq 'Post' -and
            $Body.Enabled -is [bool] -and $Body.Enabled -eq $false
        }
    }

    It 'rejects <Label> during preflight even with WhatIf and SilentlyContinue' -ForEach @(
        @{ Label = 'HTML'; Content = '<html>Sign in</html>'; ContentType = 'text/html'; StatusCode = 200 }
        @{ Label = 'invalid JSON'; Content = '{"Enabled":'; ContentType = 'application/json'; StatusCode = 200 }
        @{ Label = 'a boolean'; Content = 'true'; ContentType = 'application/json'; StatusCode = 200 }
        @{ Label = 'a single-object array'; Content = '[{"Enabled":false}]'; ContentType = 'application/json'; StatusCode = 200 }
        @{ Label = 'JSON null'; Content = 'null'; ContentType = 'application/json'; StatusCode = 200 }
        @{ Label = 'no content'; Content = ''; ContentType = 'application/json'; StatusCode = 204 }
    ) {
        $script:baselineResponse = [pscustomobject]@{
            StatusCode = $StatusCode
            Headers = @{ 'Content-Type' = $ContentType }
            Content = $Content
        }
        Mock -ModuleName M365Internals Invoke-WebRequest { $script:baselineResponse }

        # Either the transport or the merge can reject a baseline. Verify the read and its effects.
        { Set-M365AdminAppSetting -Name Bookings -Settings @{ Enabled = $true } -WhatIf -ErrorAction SilentlyContinue } |
            Should -Throw

        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 1 -ParameterFilter {
            $Method -eq 'Get' -and $Uri.AbsolutePath -ceq '/admin/api/settings/apps/bookings'
        }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Set-M365Cache -ModuleName M365Internals -Times 0 -Exactly
    }
}
