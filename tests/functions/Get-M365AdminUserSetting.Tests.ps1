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

    It 'returns grouped user settings by default' {
        $result = Get-M365AdminUserSetting

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting'
        $result.CurrentUser.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.CurrentUser'
        $result.Roles.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.Roles'
        $result.TokenWithExpiry.PSObject.TypeNames | Should -Contain 'M365Admin.UserSetting.TokenWithExpiry'
        $result.PSObject.Properties.Name | Should -Not -Contain 'UnlicensedUserCount'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 13 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter {
            $Path -eq '/admin/api/Users/getunlicenseduserscount'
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
