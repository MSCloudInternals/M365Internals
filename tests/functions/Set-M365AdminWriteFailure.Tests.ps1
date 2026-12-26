InModuleScope M365Internals {
    Describe 'admin setters with a failing REST transport' {
        BeforeEach {
            $script:m365PortalConnectionGeneration = [guid]::NewGuid()
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'tenant' }
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-RestMethod { throw 'Synthetic transport failure' }
            Mock Get-M365AdminCopilotPinPolicy { throw 'Unexpected readback' }
            Mock Get-M365AdminSettingsWriteBaseline { [pscustomobject]@{ CopilotPinningPolicy = 1 } }
            Mock Get-M365AdminUserOwnedAppSetting { [pscustomobject]@{ StoreAccess = $true } }
            Mock Get-M365PortalTenantId { 'tenant' }
            Mock Clear-M365Cache {}
        }

        AfterEach {
            $script:m365PortalConnectionGeneration = $null
            $script:m365PortalConnection = $null
            $script:m365PortalSession = $null
            $script:m365PortalHeaders = $null
        }

        It 'stops pin policy processing with <Preference>' -TestCases @(
            @{ Preference = 'Stop' }
            @{ Preference = 'SilentlyContinue' }
        ) {
            param($Preference)
            $result = $null
            $failure = $null
            try {
                $result = Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false -ErrorAction $Preference
            }
            catch { $failure = $_ }
            $result | Should -BeNullOrEmpty
            $failure.Exception.Message | Should -Match 'write outcome is unconfirmed.*No HTTP status was available'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
            Should -Invoke Clear-M365Cache -Times 0 -Exactly
            Should -Invoke Get-M365AdminCopilotPinPolicy -Times 0 -Exactly
        }

        It 'stops further user-owned app writes with <Preference>' -TestCases @(
            @{ Preference = 'Stop' }
            @{ Preference = 'SilentlyContinue' }
        ) {
            param($Preference)
            $result = $null
            $failure = $null
            try {
                $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $true -PassThru -Confirm:$false -ErrorAction $Preference
            }
            catch { $failure = $_ }
            $result | Should -BeNullOrEmpty
            $failure.Exception.Message | Should -Match 'write outcome is unconfirmed.*No HTTP status was available'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
            Should -Invoke Clear-M365Cache -Times 0 -Exactly
            Should -Invoke Get-M365AdminUserOwnedAppSetting -Times 0 -Exactly
        }

        It 'reports a partial update and clears the cache after a later transport failure with <Preference>' -TestCases @(
            @{ Preference = 'Stop' }
            @{ Preference = 'SilentlyContinue' }
        ) {
            param($Preference)
            $script:transportCalls = 0
            Mock Invoke-RestMethod {
                $script:transportCalls++
                if ($script:transportCalls -eq 2) { throw 'Synthetic transport failure' }
                return [pscustomobject]@{ ok = $true }
            }
            $result = $null
            $failure = $null
            try {
                $result = Set-M365AdminUserOwnedAppSetting -LetUsersAccessOfficeStore $true -LetUsersStartTrials $true -LetUsersAutoClaimLicenses $true -PassThru -Confirm:$false -ErrorAction $Preference
            }
            catch { $failure = $_ }
            $result | Should -BeNullOrEmpty
            $failure.Exception.Message | Should -Match 'earlier update succeeded.*write outcome is unconfirmed'
            Should -Invoke Invoke-RestMethod -Times 2 -Exactly
            Should -Invoke Clear-M365Cache -Times 1 -Exactly
            Should -Invoke Get-M365AdminUserOwnedAppSetting -Times 0 -Exactly
        }

        It 'does not clear cache or read back after a redirected pin-policy write' {
            Mock Invoke-RestMethod {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Found)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Redirect refused', $response)
            }
            { Set-M365AdminCopilotPinPolicy -Settings @{ CopilotPinningPolicy = 0 } -PassThru -Confirm:$false } |
                Should -Throw '*write outcome is unconfirmed*'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly
            Should -Invoke Clear-M365Cache -Times 0 -Exactly
            Should -Invoke Get-M365AdminCopilotPinPolicy -Times 0 -Exactly
        }
    }
}

Describe 'Full-object settings writes' -ForEach @(
    @{ Resource = 'AgentFrontierAccess'; Target = @{}; MethodName = 'Post'; Route = '/admin/api/settings/company/frontier/access'; Changes = @{ FrontierPolicy = 0 } }
    @{ Resource = 'AppSetting'; Target = @{ Name = 'OfficeScripts' }; MethodName = 'Post'; Route = '/admin/api/settings/apps/officescripts'; Changes = @{ Enabled = $false } }
    @{ Resource = 'CompanySetting'; Target = @{ Name = 'Theme' }; MethodName = 'Put'; Route = '/admin/api/Settings/company/theme/v2'; Changes = @{ Enabled = $false } }
    @{ Resource = 'CopilotPinPolicy'; Target = @{}; MethodName = 'Post'; Route = '/admin/api/settings/company/copilotpolicy/pin'; Changes = @{ CopilotPinningPolicy = 0 } }
    @{ Resource = 'Microsoft365GroupSetting'; Target = @{ Name = 'GuestUserPolicy' }; MethodName = 'Post'; Route = '/admin/api/Settings/security/guestUserPolicy'; Changes = @{ AllowGuestAccess = $false } }
    @{ Resource = 'PeopleSetting'; Target = @{ Name = 'Pronouns' }; MethodName = 'Patch'; Route = '/fd/peopleadminservice/tenant-1234/settings/pronouns'; Changes = @{ isEnabledInOrganization = $false } }
    @{ Resource = 'SecuritySetting'; Target = @{ Name = 'SecurityDefaults' }; MethodName = 'Patch'; Route = '/admin/api/identitysecurity/securitydefaults'; Changes = @{ isEnabled = $false } }
) {
    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeEach {
        $setter = "Set-M365Admin$Resource"
        $getter = "Get-M365Admin$Resource"
        Mock -ModuleName M365Internals $getter { throw 'Unexpected readback' }
        Mock -ModuleName M365Internals Clear-M365Cache {}
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteBaseline {
            [pscustomobject]@{ Existing = @('second', 'first'); Optional = 'clear me' }
        }
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { [pscustomobject]@{ Success = $true } }
    }

    It 'returns the write result for <Resource> and preserves omitted fields' {
        $expected = $Changes + @{ Existing = @('second', 'first'); Optional = $null }
        $result = & $setter @Target -Settings ($Changes + @{ Optional = $null }) -Confirm:$false

        $result.Success | Should -BeTrue
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminSettingsWriteBaseline -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Path -ceq $Route }
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq $Route -and $Method -eq $MethodName -and
            [System.Text.Json.Nodes.JsonNode]::DeepEquals(
                [System.Text.Json.Nodes.JsonNode]::Parse((ConvertTo-Json -InputObject $expected -Depth 10)),
                [System.Text.Json.Nodes.JsonNode]::Parse((ConvertTo-Json -InputObject $Body -Depth 10)))
        }
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $TenantId -eq 'tenant-1234' }
        Should -Invoke $getter -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'stops before cache invalidation and readback when <Resource> fails' {
        Mock -ModuleName M365Internals Invoke-M365AdminRestMethod { throw 'Synthetic write failure' }

        { & $setter @Target -Settings $Changes -PassThru -Confirm:$false -ErrorAction SilentlyContinue } |
            Should -Throw '*Synthetic write failure*'

        Should -Invoke Invoke-M365AdminRestMethod -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Clear-M365Cache -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke $getter -ModuleName M365Internals -Times 0 -Exactly
    }
}
