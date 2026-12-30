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
            Should -Invoke Set-M365Cache -Exactly -Times 2 -ParameterFilter { !$BrokerTTLMinutes }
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

        It 'fetches subscriptions once and permissions once per valid ID for <Section> with <Size> valid subscriptions' -ForEach @(
            foreach ($section in 'All', 'AzureSubscriptionPermissions') {
                foreach ($size in 0, 1, 3) {
                    @{ Section = $section; Size = $size }
                }
            }
        ) {
            $script:backupSubscriptions.value = @(for ($i = 0; $i -lt $Size; $i++) {
                @{ subscriptionId = "id-$i"; displayName = "Subscription $i" }
            })
            if ($Size -eq 1) {
                $script:backupSubscriptions.value += @{ subscriptionId = '  ' }
            }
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
            $previous.Prune = $script:m365CacheNextPruneAt
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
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
            $script:m365CacheNextPruneAt = $previous.Prune
        }

        It 'uses only the requested representation with a warm <View> entry' -ForEach @(
            @{ View = 'summary'; Raw = $false; Missing = 'M365AdminEnhancedRestoreStatus:Raw' }
            @{ View = 'raw'; Raw = $true; Missing = 'M365AdminEnhancedRestoreStatus' }
        ) {
            Mock Invoke-M365AdminGraphRequest {
                [pscustomobject]@{ responses = @(
                    [pscustomobject]@{ id = 'GetOffboardingSiteProtectionUnits'; status = 200; body = '12' }
                ) }
            }
            $null = Get-M365AdminEnhancedRestoreStatus
            Clear-M365Cache -CacheKey $Missing
            $hit = Get-M365AdminEnhancedRestoreStatus -Raw:$Raw
            if ($Raw) { $hit.responses[0].body | Should -BeExactly '12' }
            else { $hit.SiteOffboardingCount | Should -Be 12 }
            Should -Invoke Invoke-M365AdminGraphRequest -Exactly -Times 1

            $null = Get-M365AdminEnhancedRestoreStatus -Raw:(-not $Raw)
            Should -Invoke Invoke-M365AdminGraphRequest -Exactly -Times 2
            Get-M365Cache -CacheKey $Missing | Should -Not -BeNullOrEmpty
        }

        It 'keeps BackupRestoreSolution and BillingFeature separate in the same cache' {
            $Payload = '{"enabled":true}'
            (Get-M365AdminMicrosoft365BackupSetting -Name BillingFeature -Raw).enabled | Should -BeTrue
            $Payload = '{"serviceStatus":{"status":"disabled"}}'
            (Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Raw).serviceStatus.status | Should -BeExactly 'disabled'

            (Get-M365AdminMicrosoft365BackupSetting -Name BillingFeature -Raw).enabled | Should -BeTrue
            (Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Raw).serviceStatus.status | Should -BeExactly 'disabled'
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
        }

        It 'preserves the solution through cached reads and replaces it on Force' {
            $Payload = '{"serviceStatus":{"status":"enabled","backupServiceConsumer":"microsoft365","disableReason":null,"lastModifiedBy":{"roles":["admin"]}}}'
            $typed = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution
            $typed.PSObject.TypeNames[0] | Should -BeExactly 'M365Admin.Microsoft365BackupSetting.BackupRestoreSolution'
            $typed.ItemName | Should -BeExactly 'BackupRestoreSolution'
            $typed.Category | Should -BeExactly 'Microsoft 365 Backup'
            $typed.Endpoint | Should -BeExactly '/fd/msgraph/beta/solutions/backupRestore'
            $typed.serviceStatus.status | Should -BeExactly 'enabled'
            $raw = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Raw
            foreach ($view in $typed.RawData, $raw) {
                ConvertTo-Json -InputObject $view -Depth 5 -Compress | Should -BeExactly $Payload
            }
            Should -Invoke Invoke-WebRequest -Exactly -Times 1

            $Payload = '{"serviceStatus":{"status":"disabled"}}'
            $json = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -RawJson -Force
            ConvertTo-Json -InputObject (ConvertFrom-Json $json) -Compress | Should -BeExactly $Payload
            (Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution).serviceStatus.status | Should -BeExactly 'disabled'
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Invoke-WebRequest -Exactly -Times 2 -ParameterFilter {
                $Uri.OriginalString -ceq 'https://admin.cloud.microsoft/fd/msgraph/beta/solutions/backupRestore' -and $Method -eq 'Get'
            }
        }

        It 'preserves <Payload> as a top-level array across output modes' -ForEach @(
            @{ Payload = '[]' }
            @{ Payload = '[{"serviceStatus":{"status":"enabled"}}]' }
        ) {
            $typed = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution
            $rows = @(Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Raw)
            $json = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -RawJson
            foreach ($view in $typed.RawData, $rows, (ConvertFrom-Json -InputObject $json -NoEnumerate)) {
                ConvertTo-Json -InputObject $view -Compress | Should -BeExactly $Payload
            }
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }
    }
}
