InModuleScope M365Internals {
    Describe 'Cache lifetime at <View>' -ForEach @(
        @{ View = 'Portal'; Key = 'Fixture'; Read = { Get-M365AdminPortalData -Path '/fixture' -CacheKey Fixture -Force:$Forced } }
        @{ View = 'Directory'; Key = 'M365AdminDirectorySyncError:List'; Read = { Get-M365AdminDirectorySyncError -Raw -Force:$Forced } }
        @{ View = 'Groups'; Key = 'M365AdminGroup:Groups'; Read = { Get-M365AdminGroup -Raw -Force:$Forced } }
        @{ View = 'Restore summary'; Key = 'M365AdminEnhancedRestoreStatus'; Read = { Get-M365AdminEnhancedRestoreStatus -Force:$Forced } }
        @{ View = 'Restore raw'; Key = 'M365AdminEnhancedRestoreStatus:Raw'; Read = { Get-M365AdminEnhancedRestoreStatus -Raw -Force:$Forced } }
        @{ View = 'Intune'; Key = 'M365AdminIntuneDevice:List'; Read = { Get-M365AdminIntuneDevice -Raw -Force:$Forced } }
        @{ View = 'Broker'; Key = 'M365AdminAccessToken:GraphAT:main'; Read = { Get-M365AdminAccessToken -TokenType GraphAT -Scenario main -Force:$Forced } }
    ) {
        BeforeEach {
            $previous = @{
                Store = $script:m365CacheStore
                Prune = $script:m365CacheNextPruneAt
                Connection = $script:m365PortalConnection
                Session = $script:m365PortalSession
                Headers = $script:m365PortalHeaders
                Readback = $script:m365SettingsReadbackContext
            }
            $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'fixture' }
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalHeaders = @{}
            $script:m365SettingsReadbackContext = $null
            $script:m365CacheStore = @{}
            $script:m365CacheNextPruneAt = $null
            $clock = @{ Now = [datetime]::new(2040, 1, 1, 12, 0, 0, [DateTimeKind]::Utc); Copies = 0; Dispatches = 0 }
            Mock Get-Date { $clock.Now.ToLocalTime() }
            Mock Update-M365PortalConnectionSettings {}
            # A failed refresh leaves any prior eviction visible.
            $failure = {
                $clock.Dispatches++
                $clock.PresentAtDispatch = $script:m365CacheStore.ContainsKey($slot)
                throw 'Synthetic dispatch failure'
            }
            Mock Invoke-M365PortalRequest $failure
            Mock Invoke-M365AdminRestMethod $failure
            Mock Invoke-M365AdminGraphRequest $failure
            Mock Invoke-RestMethod $failure

            $payload = switch ($View) {
                'Intune' { '[{"Marker":"cached"}]' }
                'Broker' { 'cached' }
                default { [pscustomobject]@{ Marker = 'cached' } }
            }
            if ($View -eq 'Broker') {
                $null = Set-M365Cache -CacheKey $Key -Value $payload -BrokerTTLMinutes 1
            }
            else {
                $null = Set-M365Cache -CacheKey $Key -Value $payload
            }
            $slot = "fixture::$Key"
            $original = $script:m365CacheStore[$slot]
            $expiry = $original.NotValidAfter
            $clock.Now = $expiry.AddTicks(-1)
            $copyValue = (Get-Command Copy-M365CacheValue).ScriptBlock
            Mock Copy-M365CacheValue {
                if (++$clock.Copies -eq 1) {
                    if ($Phase -in 'during copy','replacement') { $clock.Now = $expiry }
                    if ($Phase -eq 'replacement') { $script:m365CacheStore[$slot] = $replacement }
                }
                & $copyValue -Value $Value
            }
        }

        AfterEach {
            $script:m365CacheStore = $previous.Store
            $script:m365CacheNextPruneAt = $previous.Prune
            $script:m365PortalConnection = $previous.Connection
            $script:m365PortalSession = $previous.Session
            $script:m365PortalHeaders = $previous.Headers
            $script:m365SettingsReadbackContext = $previous.Readback
        }

        It 'preserves dispatch and eviction behavior at <Phase>' -ForEach @(
            @{ Phase = 'one tick before' }
            @{ Phase = 'exact expiry' }
            @{ Phase = 'already expired' }
            @{ Phase = 'during copy' }
            @{ Phase = 'replacement' }
            @{ Phase = 'Force' }
        ) {
            $Forced = $Phase -eq 'Force'
            if ($Phase -eq 'exact expiry') { $clock.Now = $expiry }
            if ($Phase -eq 'already expired') { $clock.Now = $expiry.AddTicks(1) }
            $replacement = $original.PSObject.Copy()
            $replacement.NotValidAfter = $expiry.AddMinutes(1)
            $replacement.Value = 'newer'
            $intune = $View -eq 'Intune'
            $expired = $Phase -in 'exact expiry','already expired'
            $hit = $Phase -eq 'one tick before' -or ($intune -and $Phase -in 'during copy','replacement')
            $retained = !$expired -and (!$Forced -or $intune)
            $failedRead = $false
            try { $result = & $Read }
            catch { $failedRead = $true }
            $clock.Dispatches | Should -Be ([int](!$hit))
            $failedRead | Should -Be (!$hit)
            if ($hit) {
                $marker = if ($View -eq 'Broker') { $result } else { $result.Marker }
                ($marker -ceq 'cached') | Should -BeTrue
            }
            else {
                $clock.PresentAtDispatch | Should -Be $retained
            }
            ($clock.Copies -gt 0) | Should -Be (!$expired -and (!$Forced -or $View -eq 'Broker'))
            if (!$retained) {
                $script:m365CacheStore.ContainsKey($slot) | Should -BeFalse
            }
            else {
                $expected = if ($Phase -eq 'replacement') { $replacement } else { $original }
                [object]::ReferenceEquals($script:m365CacheStore[$slot], $expected) | Should -BeTrue
            }
        }
    }
}
