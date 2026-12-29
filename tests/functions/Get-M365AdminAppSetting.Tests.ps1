Describe 'Get-M365AdminAppSetting' {
    BeforeEach {
        $script:lastAppSettingPortalCall = $null

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastAppSettingPortalCall = [pscustomobject]@{
                Path = $Path
                CacheKey = $CacheKey
                Headers = $Headers
            }

            [pscustomobject]@{}
        }
    }

    It 'returns grouped app settings by default' {
        $result = Get-M365AdminAppSetting

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.AppSetting'
        $result.Bookings.PSObject.TypeNames | Should -Contain 'M365Admin.AppSetting.Bookings'
        $result.Cortana.Endpoint | Should -Be '/admin/api/settings/apps/cortana'
        $result.OfficeScripts.ItemName | Should -Be 'OfficeScripts'
        $result.Microsoft365OnTheWeb.Endpoint | Should -Be '/admin/api/settings/apps/officeonline'
        $result.Planner.Endpoint | Should -Be '/admin/api/settings/apps/planner'
        $result.ToDo.Endpoint | Should -Be '/admin/api/settings/apps/todo'
        $result.UserOwnedAppsAndServices.Endpoint | Should -Be '/admin/api/settings/apps/userownedapps'
        $result.PSObject.Properties.Name | Should -Not -Contain 'Briefing'
        $result.PSObject.Properties.Name | Should -Not -Contain 'Microsoft365Groups'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -in '/admin/api/settings/apps/briefing', '/admin/api/settings/apps/m365groups'
        }
    }

    It 'keeps opt-in settings out of the raw All bundle' {
        $raw = Get-M365AdminAppSetting -Name All -Raw

        $raw.PSObject.Properties.Name | Should -Not -Contain 'Briefing'
        $raw.PSObject.Properties.Name | Should -Not -Contain 'Microsoft365Groups'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 25 -Exactly
    }

    It 'reads <Name> only on request and preserves arbitrary fields' -ForEach @(
        @{ Name = 'Briefing'; ExpectedPath = '/admin/api/settings/apps/briefing' }
        @{ Name = 'Microsoft365Groups'; ExpectedPath = '/admin/api/settings/apps/m365groups' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Synthetic = [pscustomobject]@{ Values = @('x', $false, $null) } }
        }

        $result = Get-M365AdminAppSetting -Name $Name -Force
        $result.PSObject.TypeNames | Should -Contain "M365Admin.AppSetting.$Name"
        $result.ItemName | Should -BeExactly $Name
        $result.Endpoint | Should -BeExactly $ExpectedPath
        $expectedKey = "M365AdminAppSetting:$Name"
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq $ExpectedPath -and $CacheKey -ceq $expectedKey -and $Force -and
            (-not $Method -or $Method -eq 'Get') -and $null -eq $Body
        }

        $raw = Get-M365AdminAppSetting -Name $Name -Raw
        $json = Get-M365AdminAppSetting -Name $Name -RawJson | ConvertFrom-Json
        foreach ($payload in $result.RawData, $raw, $json) {
            ConvertTo-Json -InputObject $payload -Depth 5 -Compress | Should -BeExactly '{"Synthetic":{"Values":["x",false,null]}}'
        }
    }

    It 'maps <Name> to <ExpectedPath>' -TestCases @(
        @{ Name = 'Cortana'; ExpectedPath = '/admin/api/settings/apps/cortana' }
        @{ Name = 'Dynamics365ConnectionGraph'; ExpectedPath = '/admin/api/settings/apps/dcg' }
        @{ Name = 'Dynamics365SalesInsights'; ExpectedPath = '/admin/api/settings/apps/dci' }
        @{ Name = 'OfficeOnTheWebPolicies'; ExpectedPath = '/fd/ocps/user/v1.0/web/policies' }
        @{ Name = 'OfficeScripts'; ExpectedPath = '/admin/api/settings/apps/officescripts' }
        @{ Name = 'Planner'; ExpectedPath = '/admin/api/settings/apps/planner' }
        @{ Name = 'Project'; ExpectedPath = '/admin/api/settings/apps/projectonline' }
        @{ Name = 'Store'; ExpectedPath = '/admin/api/settings/apps/store' }
        @{ Name = 'TeamsProvisioningCustomization'; ExpectedPath = '/admin/api/TeamsProvisioning/Customization' }
        @{ Name = 'ToDo'; ExpectedPath = '/admin/api/settings/apps/todo' }
        @{ Name = 'UserOwnedAppsAndServices'; ExpectedPath = '/admin/api/settings/apps/userownedapps' }
    ) {
        param (
            $Name,
            $ExpectedPath
        )

        $expectedCacheKey = "M365AdminAppSetting:$Name"

        Get-M365AdminAppSetting -Name $Name | Out-Null

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq $ExpectedPath -and $CacheKey -eq $expectedCacheKey
        }
    }

    It 'uses the OfficeOnline portal context for Office Online surfaces' -TestCases @(
        @{ Name = 'OfficeOnline'; ExpectedPath = '/admin/api/settings/apps/officeonline' }
        @{ Name = 'Microsoft365OnTheWeb'; ExpectedPath = '/admin/api/settings/apps/officeonline' }
    ) {
        param (
            $Name,
            $ExpectedPath
        )

        Get-M365AdminAppSetting -Name $Name | Out-Null

        $script:lastAppSettingPortalCall.Path | Should -Be $ExpectedPath
        $script:lastAppSettingPortalCall.Headers.'x-adminapp-request' | Should -Be '/Settings/Services/:/Settings/L1/OfficeOnline'
        $script:lastAppSettingPortalCall.Headers.'x-ms-mac-appid' | Should -Be '3fda709f-4f6c-4ba7-8da3-b3d031a4d675'
        $script:lastAppSettingPortalCall.Headers.'x-ms-mac-target-app' | Should -Be 'MAC'
    }

    It 'wraps known unavailable live surfaces in standardized objects' -TestCases @(
        @{ Name = 'OfficeScripts'; ErrorMessage = 'Response status code does not indicate success: 400 (Bad Request).' }
        @{ Name = 'Dynamics365ConnectionGraph'; ErrorMessage = 'Response status code does not indicate success: 404 (Not Found).' }
        @{ Name = 'Dynamics365SalesInsights'; ErrorMessage = 'Response status code does not indicate success: 400 (Bad Request).' }
        @{ Name = 'UserOwnedAppsAndServices'; ErrorMessage = 'Response status code does not indicate success: 404 (Not Found).' }
    ) {
        param (
            $Name,
            $ErrorMessage
        )

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw $ErrorMessage
        }

        $result = Get-M365AdminAppSetting -Name $Name

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Name | Should -Be $Name
        $result.Reason | Should -Be 'ProvisioningOrLicensing'
        $result.HttpStatusCode | Should -Be ([int]($ErrorMessage -replace '.*?(400|404).*', '$1'))
        $result.Description | Should -Match 'licensed|provisioned'
        $result.SuggestedAction | Should -Match 'license|provision'
    }

    It 'returns the unavailable result in every output mode for <Name> on 404' -ForEach @(
        @{ Name = 'Briefing'; ErrorMessage = 'HTTP error 404' }
        @{ Name = 'Briefing'; ErrorMessage = 'Failed to retrieve M365 admin portal data for the requested endpoint. HTTP 404 (NotFound).' }
        @{ Name = 'Microsoft365Groups'; ErrorMessage = 'Response status code does not indicate success: 404 (Not Found).' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { throw $ErrorMessage }

        $result = Get-M365AdminAppSetting -Name $Name
        $raw = Get-M365AdminAppSetting -Name $Name -Raw
        $json = Get-M365AdminAppSetting -Name $Name -RawJson | ConvertFrom-Json
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $raw.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        foreach ($payload in $result, $raw, $json) {
            $payload.Name | Should -BeExactly $Name
            $payload.HttpStatusCode | Should -Be 404
            $payload.Reason | Should -Be 'ProvisioningOrLicensing'
            $payload.DataBacked | Should -BeFalse
        }
    }

    It 'propagates <ErrorMessage> for <Name>' -ForEach @(
        @{ Name = 'OfficeScripts'; ErrorMessage = 'HTTP error 404' }
        @{ Name = 'Dynamics365ConnectionGraph'; ErrorMessage = 'HTTP 400' }
        @{ Name = 'Briefing'; ErrorMessage = 'HTTP 403 then HTTP 404' }
        @{ Name = 'Briefing'; ErrorMessage = 'HTTP 400 (BadRequest).' }
        @{ Name = 'Microsoft365Groups'; ErrorMessage = 'Response status code does not indicate success: 400 (Bad Request).' }
        @{ Name = 'Briefing'; ErrorMessage = 'HTTP 503 (ServiceUnavailable).' }
        @{ Name = 'Microsoft365Groups'; ErrorMessage = 'The operation timed out or was canceled.' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { throw $ErrorMessage }

        { Get-M365AdminAppSetting -Name $Name } | Should -Throw -ExpectedMessage $ErrorMessage
    }

    It 'keeps grouped app settings readable when user-owned apps are unavailable' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            if ($CacheKey -eq 'M365AdminAppSetting:UserOwnedAppsAndServices') {
                throw 'Response status code does not indicate success: 404 (Not Found).'
            }

            [pscustomobject]@{}
        }

        $result = Get-M365AdminAppSetting

        $result.UserOwnedAppsAndServices.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.UserOwnedAppsAndServices.Name | Should -Be 'UserOwnedAppsAndServices'
    }

    It 'continues to throw for non-fallback app-setting errors' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 404 (Not Found).'
        }

        { Get-M365AdminAppSetting -Name Project } | Should -Throw 'Response status code does not indicate success: 404 (Not Found).'
    }
}
