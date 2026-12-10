InModuleScope M365Internals {
    Describe 'Get-M365AdminNotification' {
        BeforeEach {
            $originalSession = $script:m365PortalSession
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalSession.MaximumRedirection = 5
            $script:m365PortalSession.MaximumRetryCount = 2
            Mock Update-M365PortalConnectionSettings {}
            Mock Invoke-M365PortalPostLandingBootstrap { throw 'Unexpected portal bootstrap.' }
            Mock Get-M365Cache { throw 'Unexpected cache read.' }
            Mock Set-M365Cache { throw 'Unexpected cache write.' }
            Mock Invoke-WebRequest { throw 'Unexpected request.' }
        }

        AfterEach {
            $script:m365PortalSession = $originalSession
        }

        It 'returns the observed empty-list envelope from one bodyless GET' {
            Mock Invoke-WebRequest {
                $MaximumRedirection | Should -Be 0
                $WebSession.MaximumRetryCount | Should -Be 0
                [pscustomobject]@{
                    Content = '{"Notifications":[],"ContinuePolling":false,"PollingFreqInSecs":null,"MaxPollCount":null}'
                }
            } -ParameterFilter {
                $Uri -eq 'https://admin.cloud.microsoft/admin/api/notifications' -and
                $Method -eq 'Get' -and $null -eq $Body
            }

            $result = @(Get-M365AdminNotification)
            $result.Count | Should -Be 1
            ($result[0].Notifications -is [array]) | Should -BeTrue
            $result[0].Notifications.Count | Should -Be 0
            $result[0].ContinuePolling | Should -BeFalse
            $result[0].PSObject.Properties.Name | Should -Contain 'PollingFreqInSecs'
            $result[0].PSObject.Properties.Name | Should -Contain 'MaxPollCount'
            ($null -eq $result[0].PollingFreqInSecs) | Should -BeTrue
            ($null -eq $result[0].MaxPollCount) | Should -BeTrue
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }

        It 'fetches a fresh snapshot per invocation and preserves synthetic unknown fields and polling values' {
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    Content = '{"Notifications":[{"Synthetic":{"Timestamp":"2026-12-03T09:34:56Z"}}],"ContinuePolling":true,"PollingFreqInSecs":30,"MaxPollCount":2,"Extra":{"Value":42}}'
                }
            }

            $result = Get-M365AdminNotification
            $null = Get-M365AdminNotification

            ($result.Notifications -is [array]) | Should -BeTrue
            $result.Notifications.Count | Should -Be 1
            $result.Notifications[0].Synthetic.Timestamp | Should -BeOfType ([string])
            $result.Notifications[0].Synthetic.Timestamp | Should -BeExactly '2026-12-03T09:34:56Z'
            $result.ContinuePolling | Should -BeTrue
            $result.PollingFreqInSecs | Should -Be 30
            $result.MaxPollCount | Should -Be 2
            $result.Extra.Value | Should -Be 42
            Should -Invoke Invoke-WebRequest -Exactly -Times 2
            Should -Invoke Get-M365Cache -Exactly -Times 0
            Should -Invoke Set-M365Cache -Exactly -Times 0
            $script:m365PortalSession.MaximumRedirection | Should -Be 5
            $script:m365PortalSession.MaximumRetryCount | Should -Be 2
        }

        It 'surfaces a forbidden response after one attempt and restores the session settings' {
            Mock Invoke-WebRequest {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('Synthetic failure', $response)
            }

            { Get-M365AdminNotification } | Should -Throw '*HTTP 403*'
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
            $script:m365PortalSession.MaximumRedirection | Should -Be 5
            $script:m365PortalSession.MaximumRetryCount | Should -Be 2
        }
    }
}
