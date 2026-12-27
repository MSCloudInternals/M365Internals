Describe 'Offline settings write validation' {
    BeforeAll {
        function Invoke-ValidationFixture {
            param ([hashtable]$Options = @{ AllowLiveWrites = $true })

            # A fresh session cannot inherit the suite's imported tenant module.
            $shell = [powershell]::Create()
            try {
                $null = $shell.AddScript({
                    param ($State, $Options)
                    Import-Module Microsoft.PowerShell.Management, Microsoft.PowerShell.Utility
                    $PSModuleAutoLoadingPreference = 'None'

                    function Invoke-SettingStub {
                        [CmdletBinding(SupportsShouldProcess)]
                        [OutputType([hashtable], [pscustomobject])]
                        param ($Name, $Settings, [switch]$Force, [switch]$PassThru)

                        $command = $MyInvocation.InvocationName
                        $property = $State.Properties[$Name]
                        $toggle = $Name -in 'BingDataCollection', 'NamePronunciation', 'Pronouns'
                        $State.Calls.Add("$command/$Name")
                        if ($command -like 'Get-*') {
                            if (-not $Force) { throw 'Expected a forced getter.' }
                            $State.Reads[$Name]++
                            $step = "read$($State.Reads[$Name])"
                        }
                        else {
                            if ($PSBoundParameters['Confirm'] -ne $false -or $PassThru -eq $toggle -or
                                $Settings.Count -ne 1 -or !$Settings.ContainsKey($property)) {
                                throw 'Unexpected setter arguments.'
                            }
                            if (-not $PSCmdlet.ShouldProcess($Name, 'Update fixture')) { return }
                            $State.Writes.Add($Name)
                            $step = "write$($State.Reads[$Name])"
                            if ($toggle) {
                                $State.Toggles.Add($Settings[$property])
                            }
                            $State.Values[$Name] = $Settings[$property]
                        }

                        if ("$Name/$step" -eq $State.FaultAt) {
                            # A failed change can be followed by a restore without an intervening read.
                            $State.FaultAt = $null
                            switch ($State.Fault) {
                                'throw' { throw 'synthetic-private-error' }
                                'error' { Write-Error 'synthetic-private-error' }
                                'null' { return $null }
                                'missing' { return [pscustomobject]@{} }
                                'unavailable' {
                                    return [pscustomobject]@{ PSTypeName = 'M365Admin.UnavailableResult'; $property = $State.Values[$Name] }
                                }
                                default { return [pscustomobject]@{ $property = $State.Replacement } }
                            }
                        }

                        if ($toggle -and $Settings) { return }
                        if ($Name -eq 'Tile' -and $step -eq 'read2') {
                            # Same nested JSON with a different member order.
                            return @{ Tiles = @([ordered]@{ Flags = @($false, 0); Title = 'synthetic-private-tile' }) }
                        }
                        return [pscustomobject]@{ $property = $State.Values[$Name] }
                    }

                    foreach ($family in 'Company', 'Security', 'People', 'Microsoft365Group') {
                        Set-Alias -Name "Get-M365Admin${family}Setting" -Value Invoke-SettingStub
                        Set-Alias -Name "Set-M365Admin${family}Setting" -Value Invoke-SettingStub
                    }
                    function Invoke-DelayStub { param ($Seconds) $State.Delays.Add($Seconds) }
                    Set-Alias -Name Start-Sleep -Value Invoke-DelayStub

                    & $State.ScriptPath @Options
                }).AddArgument($state).AddArgument($Options)
                $shell.Invoke()
            }
            finally {
                $shell.Dispose()
            }
        }
    }

    BeforeEach {
        $workspace = Join-Path $TestDrive (New-Guid).Guid
        $build = New-Item -ItemType Directory -Path (Join-Path $workspace 'build')
        $source = Join-Path $PSScriptRoot '../../build/live-validate-settings-write-cmdlets.ps1'
        $artifactRoot = Join-Path $workspace 'TestResults/Artifacts'
        $state = @{
            ScriptPath = (Copy-Item -LiteralPath $source -Destination $build -PassThru).FullName
            ResultPath = Join-Path $artifactRoot 'settings-write-validation.json'
            LogPath = Join-Path $artifactRoot 'live-admin-write-expansion-log.md'
            Calls = [Collections.Generic.List[string]]::new()
            Reads = @{}
            Writes = [Collections.Generic.List[string]]::new()
            Toggles = [Collections.Generic.List[object]]::new()
            Delays = [Collections.Generic.List[int]]::new()
            Properties = @{
                HelpDesk = 'CustomSupportEnabled'; Profile = 'Name'; ReleaseTrack = 'ReleaseTrack'
                SendFromAddress = 'ServiceEnabled'; Theme = 'ShowMeControl'; Tile = 'Tiles'
                BingDataCollection = 'IsBingDataCollectionConsented'; DataAccess = 'RequireApproval'
                GuestUserPolicy = 'AllowGuestInvitations'; O365GuestUser = 'AllowGuestAccess'
                PasswordPolicy = 'NotificationDays'; PrivacyPolicy = 'PrivacyStatement'
                TenantLockbox = 'EnabledTenantLockbox'; SecurityDefaults = 'isEnabled'
                NamePronunciation = 'isEnabledInOrganization'; Pronouns = 'isEnabledInOrganization'
                GuestAccess = 'AllowGuestAccess'
            }
            Values = @{
                Profile = 'synthetic-private-profile'; PasswordPolicy = 0
                PrivacyPolicy = 'synthetic-private-policy'; NamePronunciation = $true
                Tile = @([ordered]@{ Title = 'synthetic-private-tile'; Flags = @($false, 0) })
            }
        }
        foreach ($name in $state.Properties.Keys) {
            if (!$state.Values.ContainsKey($name)) { $state.Values[$name] = $false }
        }
    }

    It 'documents live writes, opt-in and restoration risk' {
        $help = Get-Help $state.ScriptPath -Full
        $help.Synopsis | Should -Match 'live.*writes'
        $help.parameters.parameter.description.Text | Should -Match 'real tenant reads and writes'
        $help.description.Text | Should -Match 'restoration fails'
        $help.examples.example.code | Should -Match '-AllowLiveWrites'
    }

    It 'rejects absent or false opt-in before any call or artifact' {
        { Invoke-ValidationFixture @{} } | Should -Throw '*-AllowLiveWrites*'
        { Invoke-ValidationFixture @{ AllowLiveWrites = $false } } | Should -Throw '*-AllowLiveWrites*'
        $state.Calls.Count | Should -Be 0
        Test-Path (Join-Path $workspace 'TestResults') | Should -BeFalse
    }

    It 'verifies all targets, preserves JSON shapes and persists only metadata' {
        $output = Invoke-ValidationFixture
        $json = Get-Content -LiteralPath $state.ResultPath -Raw
        $output | Should -BeExactly $json.TrimEnd()
        $results = ($json | ConvertFrom-Json).Results
        $results.Count | Should -Be 18
        $results.Where({ $_.ValidationType -eq 'NoOp' }).Count | Should -Be 15
        $results.Where({ $_.ValidationType -eq 'Toggle' }).Label | Should -Be @(
            'SecurityBingDataCollection', 'PeopleNamePronunciation', 'PeoplePronouns'
        )
        $state.Calls.Count | Should -Be 60
        $state.Writes.Count | Should -Be 21
        $state.Toggles | Should -Be @($true, $false, $false, $true, $true, $false)
        $state.Delays | Should -Be @(5, 5, 5, 5, 5, 5)
        $state.Values.Tile | Should -HaveCount 1
        $state.Values.Tile -is [array] | Should -BeTrue
        $log = Get-Content -LiteralPath $state.LogPath -Raw
        "$json $log" | Should -Not -Match 'synthetic-private|OriginalValue|UpdatedValue|RestoredValue|\b(true|false)\b'
    }

    It 'rejects <Fault> at <At> before writing that target' -ForEach @(
        @{ At = 'HelpDesk/read1'; Fault = 'null' }
        @{ At = 'HelpDesk/read1'; Fault = 'missing' }
        @{ At = 'HelpDesk/read1'; Fault = 'nullValue' }
        @{ At = 'Profile/read1'; Fault = 'unavailable' }
        @{ At = 'BingDataCollection/read1'; Fault = 'missing' }
        @{ At = 'BingDataCollection/read1'; Fault = 'nullValue' }
        @{ At = 'BingDataCollection/read1'; Fault = 'unavailable' }
        @{ At = 'BingDataCollection/read1'; Fault = 'text'; Replacement = 'false' }
        @{ At = 'BingDataCollection/read1'; Fault = 'number'; Replacement = 0 }
    ) {
        $state.FaultAt = $At
        $state.Fault = $Fault
        $state.Replacement = $Replacement
        { Invoke-ValidationFixture } | Should -Throw '*baseline*'
        $state.Writes | Should -Not -Contain ($At -split '/')[0]
        Test-Path $state.ResultPath | Should -BeFalse
    }

    It 'fails closed on <Fault> at <At> and clears prior success' -ForEach @(
        @{ At = 'HelpDesk/write1'; Fault = 'text'; Replacement = 'false'; Stage = 'PassThru' }
        @{ At = 'HelpDesk/write1'; Fault = 'error'; Stage = 'PassThru' }
        @{ At = 'HelpDesk/write1'; Fault = 'null'; Stage = 'PassThru' }
        @{ At = 'HelpDesk/read2'; Fault = 'missing'; Stage = 'forced readback' }
        @{ At = 'Profile/read2'; Fault = 'unavailable'; Stage = 'forced readback' }
        @{ At = 'Profile/read2'; Fault = 'case'; Replacement = 'Synthetic-private-profile'; Stage = 'forced readback' }
        @{ At = 'Tile/write1'; Fault = 'order'; Replacement = @(@{ Title = 'synthetic-private-tile'; Flags = @(0, $false) }); Stage = 'PassThru' }
        @{ At = 'Tile/read2'; Fault = 'shape'; Replacement = @{ Title = 'synthetic-private-tile'; Flags = @($false, 0) }; Stage = 'forced readback' }
    ) {
        $null = New-Item -ItemType Directory -Path $artifactRoot
        Set-Content -LiteralPath $state.ResultPath -Value 'previous success'
        $state.FaultAt = $At
        $state.Fault = $Fault
        $state.Replacement = $Replacement
        { Invoke-ValidationFixture } | Should -Throw "*$Stage*"
        Test-Path $state.ResultPath | Should -BeFalse
    }

    It 'attempts restoration and fails on <Fault> at <Step>' -ForEach @(
        @{ Step = 'write1'; Fault = 'throw'; Stage = 'change' }
        @{ Step = 'read2'; Fault = 'mismatch'; Replacement = $false; Stage = 'change' }
        @{ Step = 'read2'; Fault = 'text'; Replacement = 'true'; Stage = 'change' }
        @{ Step = 'read2'; Fault = 'throw'; Stage = 'change' }
        @{ Step = 'write2'; Fault = 'throw'; Stage = 'restoration' }
        @{ Step = 'read3'; Fault = 'mismatch'; Replacement = $true; Stage = 'restoration' }
        @{ Step = 'read3'; Fault = 'text'; Replacement = 'false'; Stage = 'restoration' }
        @{ Step = 'read3'; Fault = 'error'; Stage = 'restoration' }
    ) {
        $state.FaultAt = "BingDataCollection/$Step"
        $state.Fault = $Fault
        $state.Replacement = $Replacement
        $failure = { Invoke-ValidationFixture } | Should -Throw "*SecurityBingDataCollection*$Stage*" -PassThru
        $failure.Exception.Message | Should -Not -Match 'synthetic-private'
        $state.Toggles | Should -Be @($true, $false)
        if ($Step -ne 'write2') {
            $state.Calls[-1] | Should -Be 'Get-M365AdminSecuritySetting/BingDataCollection'
        }
        $state.Writes | Should -Not -Contain 'DataAccess'
        Test-Path $state.ResultPath | Should -BeFalse
        Get-Content -LiteralPath $state.LogPath -Raw | Should -Not -Match 'synthetic-private|SecurityBingDataCollection'
    }
}
