InModuleScope M365Internals {
    Describe 'Enhanced restore and Microsoft 365 Backup' {
        BeforeEach {
            Mock Update-M365PortalConnectionSettings {}
            Mock Get-M365PortalContextHeaders { @{} }
            Mock Get-M365Cache {}
            Mock Clear-M365Cache {}
            Mock Set-M365Cache {}
            $script:backupSubscriptions = [pscustomobject]@{ value = $null }
            Mock Get-M365AdminPortalData {
                if ($Path -eq '/admin/api/syntexbilling/azureSubscriptions') {
                    return $script:backupSubscriptions
                }
                [pscustomobject]@{ Path = $Path }
            }
            $script:restoreBatch = [pscustomobject]@{
                marker = 'original'
                responses = @(
                    @{ id = 'GetOffboardingDriveProtectionUnits'; status = 200; body = 'pending' }
                    @{ id = 'GetOffboardingSiteProtectionUnits'; status = 200; body = $null }
                    @{ id = 'GetOffboardingMailboxProtectionUnits'; status = 200; body = '007' }
                )
            }
            Mock Invoke-M365AdminGraphRequest { $script:restoreBatch }
        }

        AfterEach {
            $script:restoreBatch = $script:backupSubscriptions = $null
        }

        It 'preserves null and unknown bodies while parsing count text' {
            $status = Get-M365AdminEnhancedRestoreStatus
            $status.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.EnhancedRestoreStatus'
            ($null -eq $status.SiteOffboardingCount) | Should -BeTrue
            $status.DriveOffboardingCount | Should -BeExactly 'pending'
            $status.MailboxOffboardingCount | Should -BeOfType ([int])
            $status.MailboxOffboardingCount | Should -Be 7
            $status.RawResponses[2].body | Should -BeExactly '007'
            Should -Invoke Set-M365Cache -Exactly -Times 2 -ParameterFilter { $TTLMinutes -eq 15 }
        }

        It 'keeps structured and oversized values and ignores failed counts without caching' {
            $script:restoreBatch.responses[0].body = @{ state = 'waiting' }
            $script:restoreBatch.responses[1].body = '999999999999'
            $script:restoreBatch.responses[2].status = 403
            $status = Get-M365AdminEnhancedRestoreStatus
            $status.DriveOffboardingCount.state | Should -Be 'waiting'
            $status.SiteOffboardingCount | Should -BeExactly '999999999999'
            ($null -eq $status.MailboxOffboardingCount) | Should -BeTrue
            Should -Invoke Set-M365Cache -Times 0
        }

        It 'keeps false and fractional bodies distinct from a numeric zero' {
            $script:restoreBatch.responses[0].body = $false
            $script:restoreBatch.responses[1].body = 1.5
            $script:restoreBatch.responses[2].body = [long]0
            $status = Get-M365AdminMicrosoft365BackupSetting -Name EnhancedRestoreStatus -Force
            $status.DriveOffboardingCount | Should -BeOfType ([bool])
            $status.DriveOffboardingCount | Should -BeFalse
            $status.SiteOffboardingCount | Should -Be 1.5
            $status.MailboxOffboardingCount | Should -BeOfType ([int])
            $status.MailboxOffboardingCount | Should -Be 0
            Should -Invoke Invoke-M365AdminGraphRequest -Times 1 -Exactly
        }

        It 'projects <Shape> responses as an empty array and preserves the raw batch' -ForEach @(
            @{ Shape = 'missing'; Batch = @{ marker = 'original' } }
            @{ Shape = 'null'; Batch = @{ responses = $null } }
            @{ Shape = 'empty'; Batch = @{ responses = @() } }
        ) {
            $script:restoreBatch = [pscustomobject]$Batch
            $expected = ConvertTo-Json -InputObject $script:restoreBatch
            $status = Get-M365AdminEnhancedRestoreStatus
            ($status.RawResponses -is [array]) | Should -BeTrue
            $status.RawResponses.Count | Should -Be 0
            ($null -eq $status.SiteOffboardingCount) | Should -BeTrue
            Get-M365AdminEnhancedRestoreStatus -RawJson | Should -BeExactly $expected
        }

        It 'returns the complete batch for each raw view' {
            $expected = ConvertTo-Json -InputObject $script:restoreBatch
            (Get-M365AdminEnhancedRestoreStatus -Raw | ConvertTo-Json) | Should -BeExactly $expected
            Get-M365AdminEnhancedRestoreStatus -RawJson | Should -BeExactly $expected
            Should -Invoke Invoke-M365AdminGraphRequest -Times 2 -Exactly
        }

        It 'reads only BackupRestoreSolution once for <View> output with Force=<Refresh>' -ForEach @(
            @{ View = 'typed'; Arguments = @{}; Refresh = $false }
            @{ View = 'typed'; Arguments = @{}; Refresh = $true }
            @{ View = 'raw'; Arguments = @{ Raw = $true }; Refresh = $false }
            @{ View = 'JSON'; Arguments = @{ RawJson = $true }; Refresh = $true }
        ) {
            Mock Get-M365AdminPortalData {
                [pscustomobject]@{
                    serviceStatus = [pscustomobject]@{
                        status = 'enabled'
                        backupServiceConsumer = 'microsoft365'
                        disableReason = $null
                        lastModifiedBy = [pscustomobject]@{ roles = @('admin') }
                    }
                }
            } -ParameterFilter { $Path -ceq '/fd/msgraph/beta/solutions/backupRestore' }

            $result = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Force:$Refresh @Arguments
            if ($View -eq 'typed') {
                $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Microsoft365BackupSetting.BackupRestoreSolution'
                $result.ItemName | Should -BeExactly 'BackupRestoreSolution'
                $result.Category | Should -BeExactly 'Microsoft 365 Backup'
                $result.Endpoint | Should -BeExactly '/fd/msgraph/beta/solutions/backupRestore'
                $result.serviceStatus.status | Should -BeExactly 'enabled'
                $result = $result.RawData
            }
            elseif ($View -eq 'JSON') {
                $result | Should -BeOfType ([string])
                $result = ConvertFrom-Json -InputObject $result
            }

            $result.PSObject.Properties.Name | Should -BeExactly @('serviceStatus')
            $result.serviceStatus.status | Should -BeExactly 'enabled'
            $result.serviceStatus.backupServiceConsumer | Should -BeExactly 'microsoft365'
            $result.serviceStatus.PSObject.Properties.Name | Should -Contain 'disableReason'
            ($null -eq $result.serviceStatus.disableReason) | Should -BeTrue
            ($result.serviceStatus.lastModifiedBy.roles -is [array]) | Should -BeTrue
            $result.serviceStatus.lastModifiedBy.roles | Should -BeExactly @('admin')

            Should -Invoke Get-M365AdminPortalData -Exactly -Times 1
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 1 -ParameterFilter {
                $Path -ceq '/fd/msgraph/beta/solutions/backupRestore' -and (-not $Method -or $Method -eq 'Get') -and
                $CacheKey -ceq 'M365AdminMicrosoft365BackupSetting:BackupRestoreSolution' -and
                [bool]$Force -eq $Refresh
            }
            Should -Invoke Invoke-M365AdminGraphRequest -Times 0
        }

        It 'keeps the existing array handling for <Section>' -ForEach @(
            @{ Section = 'AzureSubscriptions' }
            @{ Section = 'BillingFeature' }
            @{ Section = 'EnhancedRestoreFeature' }
        ) {
            $null = Get-M365AdminMicrosoft365BackupSetting -Name $Section
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 1 -ParameterFilter { -not $PreserveJsonArray }
        }

        It 'uses one forced batch and skips null subscriptions and BackupRestoreSolution for <Selection>' -ForEach @(
            @{ Selection = 'default'; Arguments = @{} }
            @{ Selection = 'All'; Arguments = @{ Name = 'All' } }
        ) {
            $bundle = Get-M365AdminMicrosoft365BackupSetting -Force @Arguments
            $bundle.AvailableItems | Should -BeExactly @(
                'BillingFeature', 'AzureSubscriptions', 'AzureSubscriptionPermissions', 'EnhancedRestoreFeature', 'EnhancedRestoreStatus'
            )
            $bundle.RawData.PSObject.Properties.Name | Should -Not -Contain 'BackupRestoreSolution'
            $bundle.EnhancedRestoreStatus.MailboxOffboardingCount | Should -Be 7
            $bundle.RawData.EnhancedRestoreStatus.responses[2].body | Should -BeExactly '007'
            $bundle.RawData.EnhancedRestoreStatus.marker | Should -Be 'original'
            $bundle.RawData.AzureSubscriptionPermissions.Count | Should -Be 0
            $bundle.AzureSubscriptionPermissions.Items.Count | Should -Be 0
            Should -Invoke Get-M365AdminPortalData -Exactly -Times 3
            Should -Invoke Get-M365AdminPortalData -Times 0 -ParameterFilter { $Path -eq '/fd/msgraph/beta/solutions/backupRestore' }
            Should -Invoke Get-M365AdminPortalData -Times 0 -ParameterFilter { $Path -like '*/permissions' }
            Should -Invoke Invoke-M365AdminGraphRequest -Exactly -Times 1
        }

        It 'returns empty permission JSON for null subscriptions' {
            Get-M365AdminMicrosoft365BackupSetting -Name AzureSubscriptionPermissions -RawJson | Should -BeExactly '[]'
            Should -Invoke Get-M365AdminPortalData -Times 1 -Exactly
        }

        It 'fetches subscriptions once and permissions once per entry for <Section> with <Size> subscriptions' -ForEach @(
            foreach ($section in 'All', 'AzureSubscriptionPermissions') {
                foreach ($size in 0, 1, 3) {
                    @{ Section = $section; Size = $size }
                }
            }
        ) {
            $script:backupSubscriptions.value = @(for ($i = 0; $i -lt $Size; $i++) {
                @{ subscriptionId = "id-$i"; displayName = "Subscription $i" }
            })
            $result = Get-M365AdminMicrosoft365BackupSetting -Name $Section -Force
            if ($Section -eq 'All') {
                $result = $result.AzureSubscriptionPermissions
            }
            $result.Items.Count | Should -Be $Size
            $result.RawData.Count | Should -Be $Size
            for ($i = 0; $i -lt $Size; $i++) {
                $result.Items[$i].SubscriptionId | Should -Be "id-$i"
                $result.Items[$i].DisplayName | Should -Be "Subscription $i"
                $result.Items[$i].Permissions.Path | Should -Be "/admin/api/syntexbilling/azureSubscriptions/id-$i/permissions"
            }
            Should -Invoke Get-M365AdminPortalData -Times 1 -Exactly -ParameterFilter { $Path -eq '/admin/api/syntexbilling/azureSubscriptions' }
            Should -Invoke Get-M365AdminPortalData -Times $Size -Exactly -ParameterFilter { $Path -like '*/permissions' }
        }

        It 'requests permissions only for actual subscriptions in a forced raw bundle' {
            $script:backupSubscriptions.value = @($null, @{ subscriptionId = 'abc'; displayName = 'Example' })
            $raw = Get-M365AdminMicrosoft365BackupSetting -Force -Raw
            $raw.AzureSubscriptionPermissions.Count | Should -Be 1
            $raw.AzureSubscriptionPermissions[0].Permissions.Path | Should -Be '/admin/api/syntexbilling/azureSubscriptions/abc/permissions'
            $raw.EnhancedRestoreStatus.marker | Should -Be 'original'
            Should -Invoke Get-M365AdminPortalData -Times 1 -Exactly -ParameterFilter { $Path -like '*/permissions' -and $Force }
            Should -Invoke Invoke-M365AdminGraphRequest -Times 1 -Exactly
        }
    }

    Describe 'BackupRestoreSolution transport and cache' {
        BeforeEach {
            $previous = @{}
            $previous.Session = $script:m365PortalSession
            $previous.Headers = $script:m365PortalHeaders
            $previous.Cache = $script:m365CacheStore
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            $script:m365CacheStore = @{}
            Mock Update-M365PortalConnectionSettings {}
            Mock Test-M365PortalConnectionNeedsRefresh { $false }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    StatusCode = 200
                    Headers    = @{ 'Content-Type' = 'application/json' }
                    Content    = $Payload
                }
            }
        }

        AfterEach {
            $script:m365PortalSession = $previous.Session
            $script:m365PortalHeaders = $previous.Headers
            $script:m365CacheStore = $previous.Cache
        }

        It 'preserves <Payload> in <View> output on cold, forced and warm reads' -ForEach @(
            foreach ($view in 'typed', 'JSON', 'raw') {
                @{ View = $view; Payload = '[{"serviceStatus":{"status":"enabled"}}]' }
                @{ View = $view; Payload = '[]' }
                @{ View = $view; Payload = '{"serviceStatus":{"status":"enabled"}}' }
            }
        ) {
            foreach ($read in 'cold', 'forced', 'warm') {
                $refresh = $read -eq 'forced'
                if ($View -eq 'typed') {
                    $result = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Force:$refresh
                    $result.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Microsoft365BackupSetting.BackupRestoreSolution'
                    ($result.RawData -is [array]) | Should -Be $Payload.StartsWith('[')
                    ConvertTo-Json -InputObject $result.RawData -Compress | Should -BeExactly $Payload
                }
                elseif ($View -eq 'JSON') {
                    $json = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Force:$refresh -RawJson
                    $json | Should -BeOfType ([string])
                    $decoded = ConvertFrom-Json -InputObject $json -NoEnumerate
                    ConvertTo-Json -InputObject $decoded -Compress | Should -BeExactly $Payload
                }
                else {
                    $rows = @(Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Force:$refresh -Raw)
                    $expected = if ($Payload.StartsWith('[')) { $Payload } else { "[$Payload]" }
                    ConvertTo-Json -InputObject $rows -Compress | Should -BeExactly $expected
                }

                $requests = if ($read -eq 'cold') { 1 } else { 2 }
                Should -Invoke Invoke-WebRequest -Exactly -Times $requests
            }
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                $Uri.OriginalString -ceq 'https://admin.cloud.microsoft/fd/msgraph/beta/solutions/backupRestore' -and $Method -eq 'Get'
            }
        }
    }
}
