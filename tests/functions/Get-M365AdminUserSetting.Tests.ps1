Describe 'Get-M365AdminUserSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/admin/api/users/currentUser' {
                    [pscustomobject]@{
                        UserInfo = [pscustomobject]@{
                            ObjectId = 'user-1'
                        }
                    }
                }
                '/admin/api/users/getuserroles' {
                    [pscustomobject]@{
                        PrincipalId = $Body.PrincipalId
                        Roles = @('Global Administrator')
                    }
                }
                default {
                    [pscustomobject]@{
                        Path = $Path
                    }
                }
            }
        }
    }

    It 'uses the same current user for roles on a forced <Selection> read' -ForEach @(
        @{ Selection = 'All'; Count = 12 }
        @{ Selection = 'Roles'; Count = 2 }
    ) {
        $null = Get-M365AdminUserSetting -Name $Selection -Force -Raw
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times $Count -Exactly -ParameterFilter { $Force }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/users/currentUser'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/users/getuserroles' -and $Body.PrincipalId -ceq 'user-1'
        }
    }

    It 'stops <Selection> before sending a role principal from a previous connection' -ForEach @(
        @{ Selection = 'All'; SwitchPath = '/admin/api/users/products' }
        @{ Selection = 'Roles'; SwitchPath = '/admin/api/users/currentUser' }
    ) {
        InModuleScope M365Internals -Parameters @{ ViewName = $Selection; ChangeAt = $SwitchPath } {
            $original = $script:m365PortalConnectionGeneration
            try {
                Mock Get-M365AdminPortalData {
                    if ($Path -eq $ChangeAt) {
                        $script:m365PortalConnectionGeneration = [guid]::NewGuid()
                    }
                    [pscustomobject]@{ ObjectId = 'user-1' }
                }
                { Get-M365AdminUserSetting -Name $ViewName -Force -Raw } | Should -Throw '*connection changed*'
                Should -Invoke Get-M365AdminPortalData -Times 0 -Exactly -ParameterFilter {
                    $Path -eq '/admin/api/users/getuserroles'
                }
            }
            finally { $script:m365PortalConnectionGeneration = $original }
        }
    }

    It 'keeps opt-in settings out of the <Selection> bundle' -ForEach @(
        @{ Selection = 'default'; Arguments = @{} }
        @{ Selection = 'All'; Arguments = @{ Name = 'All' } }
    ) {
        $result = Get-M365AdminUserSetting @Arguments

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting'
        $result.CurrentUser.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.CurrentUser'
        $result.Roles.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.Roles'
        $result.TokenWithExpiry.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.TokenWithExpiry'
        $result.AvailableItems | Should -BeExactly @(
            'AdministrativeUnits', 'CommonDvPreferences', 'ContextualAlerts', 'CurrentUser',
            'DashboardLayout', 'GccTenant', 'ListUsers', 'Products', 'Roles', 'SvInfo',
            'TeamsSettingsInfo', 'TokenWithExpiry'
        )
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 12 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -in '/admin/api/Users/getunlicenseduserscount', '/admin/api/rememberpreferences',
                '/admin/api/navigation/darkmode', '/admin/api/rbac/adminunit/customization', '/admin/api/rbac/roles/customization'
        }
    }

    It 'preserves CommonDvPreferences arrays, booleans and explicit nulls in typed, raw and JSON output' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                CommonDashboardViewPreferences = [pscustomobject]@{
                    ViewToShow = 'synthetic-view'
                    ShowDashboardSwitcherTeachingBubble = $false
                    EligibleDashboards = @('synthetic-dashboard')
                    DismissProductFeedbackTopActions = $null
                    DismissDashboardHeaderTeachingBubble = $null
                    DismissDynamicCommandBarTeachingBubble = $true
                    ShouldShowDashboardHeaderTeachingBubble = $false
                    HasPreviouslyOptedOutOfBigMac = $true
                }
                CurrentViewInfo = $null
            }
        } -ParameterFilter {
            $Path -ceq '/admin/api/users/getcommondvpreferences' -and (-not $Method -or $Method -eq 'Get')
        }

        $typed = Get-M365AdminUserSetting -Name CommonDvPreferences
        $raw = Get-M365AdminUserSetting -Name CommonDvPreferences -Raw
        $json = Get-M365AdminUserSetting -Name CommonDvPreferences -RawJson

        $typed.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.CommonDvPreferences'
        $typed.Endpoint | Should -BeExactly '/admin/api/users/getcommondvpreferences'
        $json | Should -BeOfType ([string])
        $decoded = ConvertFrom-Json -InputObject $json
        foreach ($unwrapped in $typed.RawData, $raw, $decoded) {
            $unwrapped.PSObject.Properties.Name | Should -Not -Contain 'RawData'
        }
        foreach ($payload in $typed, $typed.RawData, $raw, $decoded) {
            $payload.PSObject.Properties.Name | Should -Contain 'CurrentViewInfo'
            ($null -eq $payload.CurrentViewInfo) | Should -BeTrue
            $preferences = $payload.CommonDashboardViewPreferences
            $preferences.ViewToShow | Should -BeExactly 'synthetic-view'
            ($preferences.EligibleDashboards -is [array]) | Should -BeTrue
            $preferences.EligibleDashboards | Should -BeExactly @('synthetic-dashboard')
            $preferences.ShowDashboardSwitcherTeachingBubble | Should -BeOfType ([bool])
            $preferences.ShowDashboardSwitcherTeachingBubble | Should -BeFalse
            $preferences.DismissDynamicCommandBarTeachingBubble | Should -BeTrue
            $preferences.ShouldShowDashboardHeaderTeachingBubble | Should -BeOfType ([bool])
            $preferences.ShouldShowDashboardHeaderTeachingBubble | Should -BeFalse
            $preferences.HasPreviouslyOptedOutOfBigMac | Should -BeTrue
            foreach ($field in 'DismissProductFeedbackTopActions', 'DismissDashboardHeaderTeachingBubble') {
                $preferences.PSObject.Properties.Name | Should -Contain $field
                ($null -eq $preferences.$field) | Should -BeTrue
            }
        }
    }

    It 'preserves dashboard layout metadata in typed leaf output' {
        $result = Get-M365AdminUserSetting -Name DashboardLayout -CardCategory 7 -Culture 'fr-FR'

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.DashboardLayout'
        $result.CardCategory | Should -Be 7
        $result.Culture | Should -Be 'fr-FR'
        $result.Endpoint | Should -Be '/admin/api/users/dashboardlayout?cardCategory=7&culture=fr-FR'
    }

    It 'preserves token audience metadata in typed leaf output' {
        $result = Get-M365AdminUserSetting -Name TokenWithExpiry -TokenAudience 'https://admin.microsoft.com/'

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.TokenWithExpiry'
        $result.TokenAudience | Should -Be 'https://admin.microsoft.com/'
        $result.Endpoint | Should -Be '/admin/api/users/tokenWithExpiry'
    }
}

InModuleScope M365Internals {
    Describe 'Get-M365AdminUserSetting opt-in preferences' {
        BeforeEach {
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest { throw 'Unexpected user preference request.' }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers = @{ 'Content-Type' = 'application/json' }
                    Content = $Json
                }
            } -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and $null -eq $Body
            }
        }

        AfterEach {
            $script:m365PortalSession = $null
            $script:m365CacheStore = @{}
        }

        It 'preserves <View> fields across typed, raw, cached and forced reads' -ForEach @(
            @{
                View = 'DarkMode'
                Route = '/admin/api/navigation/darkmode'
                Json = '{"IsDarkModeOn":false}'
            }
            @{
                View = 'AdministrativeUnitCustomization'
                Route = '/admin/api/rbac/adminunit/customization'
                Json = '{"IsCompactMode":false}'
            }
            @{
                View = 'DirectoryRoleCustomization'
                Route = '/admin/api/rbac/roles/customization'
                Json = '{"ColumnVisibility":{"Category":false,"Description":true,"IsFavorited":false},"FavoritedRoles":[],"IsCompactMode":false,"ShowLess":true,"ShownColumns":null,"workloadType":0}'
            }
        ) {
            $typed = Get-M365AdminUserSetting -Name $View
            $raw = Get-M365AdminUserSetting -Name $View -Raw
            $decoded = Get-M365AdminUserSetting -Name $View -RawJson | ConvertFrom-Json
            $typed.PSObject.TypeNames | Should -Contain "M365Admin.UserSetting.$View"
            $typed.ItemName | Should -BeExactly $View
            $typed.Endpoint | Should -BeExactly $Route
            $fields = ($Json | ConvertFrom-Json).PSObject.Properties.Name
            $projected = $typed | Select-Object -Property $fields
            foreach ($payload in $projected, $typed.RawData, $raw, $decoded) {
                ConvertTo-Json -InputObject $payload -Depth 5 -Compress | Should -BeExactly $Json
            }
            Get-M365Cache -CacheKey "M365AdminUserSetting:$View" | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            $null = Get-M365AdminUserSetting -Name $View -Force
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
            if ($View -eq 'DarkMode') {
                Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter {
                    $Headers['x-adminapp-request'] -ceq '/homepage'
                }
            }
        }

        It 'preserves <Size> remembered preference groups and nested values on fresh and cached reads' -ForEach @(
            @{ Size = 0; Route = '/admin/api/rememberpreferences'; Json = '[]' }
            @{ Size = 1; Route = '/admin/api/rememberpreferences'; Json = '[{"Key":"one","Value":[{"Key":"flag","Value":false}]}]' }
            @{ Size = 2; Route = '/admin/api/rememberpreferences'; Json = '[{"Key":"one","Value":[]},{"Key":"two","Value":[{"Key":"count","Value":0},{"Key":"mode","Value":"test"}]}]' }
        ) {
            $typed = Get-M365AdminUserSetting -Name RememberPreferences
            $typed.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.RememberPreferences'
            $typed.Endpoint | Should -BeExactly $Route
            $raw = @(Get-M365AdminUserSetting -Name RememberPreferences -Raw)
            $cached = Get-M365AdminUserSetting -Name RememberPreferences -RawJson
            $decoded = ConvertFrom-Json -InputObject $cached -NoEnumerate
            foreach ($groups in $typed.Items, $typed.RawData, $raw, $decoded) {
                ($groups -is [array]) | Should -BeTrue
                $groups.Count | Should -Be $Size
                ConvertTo-Json -InputObject $groups -Depth 5 -Compress | Should -BeExactly $Json
            }
            Get-M365Cache -CacheKey 'M365AdminUserSetting:RememberPreferences' | Should -Not -BeNullOrEmpty
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly
            Get-M365AdminUserSetting -Name RememberPreferences -Force -RawJson | Should -BeExactly $cached
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly
        }

        It 'keeps <View> HTTP 204 distinct from a populated or empty payload' -ForEach @(
            @{ View = 'RememberPreferences'; Route = '/admin/api/rememberpreferences' }
            @{ View = 'DirectoryRoleCustomization'; Route = '/admin/api/rbac/roles/customization' }
        ) {
            Mock Invoke-WebRequest {
                [pscustomobject]@{ StatusCode = 204; Headers = @{}; Content = '' }
            } -ParameterFilter {
                $Uri -ceq "https://admin.cloud.microsoft$Route" -and $Method -eq 'Get' -and $null -eq $Body
            }

            $typed = Get-M365AdminUserSetting -Name $View
            $typed.PSObject.TypeNames | Should -Contain "M365Admin.UserSetting.$View"
            $typed.Endpoint | Should -BeExactly $Route
            $typed.PSObject.Properties.Name | Should -BeExactly @('ItemName', 'Category', 'Endpoint', 'RawData')
            ($null -eq $typed.RawData) | Should -BeTrue
            ($null -eq (Get-M365AdminUserSetting -Name $View -Raw)) | Should -BeTrue
            ($null -eq (Get-M365AdminUserSetting -Name $View -RawJson)) | Should -BeTrue
            Should -Invoke Invoke-WebRequest -Times 3 -Exactly
        }
    }
}
