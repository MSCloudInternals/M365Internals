InModuleScope M365Internals {
    Describe 'Get-M365AdminNotification' {
        BeforeEach {
            $originalSession = $script:m365PortalSession
            $originalHeaders = $script:m365PortalHeaders
            $originalConnection = $script:m365PortalConnection
            $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
            $script:m365PortalSession.MaximumRedirection = 5
            $script:m365PortalSession.MaximumRetryCount = 2
            Mock Invoke-M365PortalPostLandingBootstrap { throw 'Unexpected portal bootstrap.' }
            Mock Get-M365Cache { throw 'Unexpected cache read.' }
            Mock Set-M365Cache { throw 'Unexpected cache write.' }
            Mock Invoke-WebRequest { throw 'Unexpected request.' }
        }

        AfterEach {
            $script:m365PortalSession = $originalSession
            $script:m365PortalHeaders = $originalHeaders
            $script:m365PortalConnection = $originalConnection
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
            $result[0].PSTypeNames[0] | Should -BeExactly 'M365Admin.Notification'
            (Get-Command Get-M365AdminNotification).OutputType.Name | Should -Contain 'M365Admin.Notification'
            $result[0].PSObject.Properties.Name | Should -BeExactly @('Notifications', 'ContinuePolling', 'PollingFreqInSecs', 'MaxPollCount')
            ($result[0].Notifications -is [array]) | Should -BeTrue
            $result[0].Notifications.Count | Should -Be 0
            $result[0].ContinuePolling | Should -BeFalse
            $result[0].PSObject.Properties.Name | Should -Contain 'PollingFreqInSecs'
            $result[0].PSObject.Properties.Name | Should -Contain 'MaxPollCount'
            ($null -eq $result[0].PollingFreqInSecs) | Should -BeTrue
            ($null -eq $result[0].MaxPollCount) | Should -BeTrue
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
        }

        It 'uses stored headers and sends only the snapshot GET when the route cookie is missing' {
            $portalUri = [uri]'https://admin.cloud.microsoft/'
            foreach ($name in 'RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie') {
                $script:m365PortalSession.Cookies.Add($portalUri, [System.Net.Cookie]::new($name, 'synthetic-auth-cookie', '/'))
            }
            $script:m365PortalSession.Cookies.Add($portalUri, [System.Net.Cookie]::new('s.AjaxSessionKey', 'synthetic-cookie-key', '/'))
            $script:m365PortalSession.Cookies.Add($portalUri, [System.Net.Cookie]::new('UserLoginRef', '%2Fhomepage', '/'))
            $script:m365PortalSession.Cookies.Add($portalUri, [System.Net.Cookie]::new('s.UserTenantId', '11111111-1111-1111-1111-111111111111', '/'))
            $script:m365PortalHeaders = @{ AjaxSessionKey = 'synthetic-stored-key' }
            Mock Invoke-WebRequest {
                [pscustomobject]@{
                    Content = '{"Notifications":[],"ContinuePolling":false,"PollingFreqInSecs":null,"MaxPollCount":null}'
                }
            } -ParameterFilter {
                $Uri -eq 'https://admin.cloud.microsoft/admin/api/notifications' -and
                $Method -eq 'Get' -and $null -eq $Body
            }

            $null = Get-M365AdminNotification

            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
            Should -Invoke Invoke-WebRequest -Exactly -Times 1 -ParameterFilter {
                $Headers.AjaxSessionKey -eq 'synthetic-stored-key'
            }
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

        It 'returns one <Mode> snapshot without polling or changing the date text' -ForEach @(
            @{ Mode = 'raw'; Options = @{ Raw = $true } }
            @{ Mode = 'JSON'; Options = @{ RawJson = $true } }
            @{ Mode = 'JSON over raw'; Options = @{ RawJson = $true; Raw = $true } }
        ) {
            $content = '{"Notifications":[{"At":"2026-12-03T09:34:56.000+02:00"}],"ContinuePolling":true,"PollingFreqInSecs":1,"MaxPollCount":2,"Extra":42}'
            Mock Invoke-WebRequest {
                [pscustomobject]@{ Content = $content }
            } -ParameterFilter {
                $Method -eq 'Get' -and $Uri -eq 'https://admin.cloud.microsoft/admin/api/notifications' -and
                $null -eq $Body -and $MaximumRedirection -eq 0 -and $WebSession.MaximumRetryCount -eq 0
            }

            $snapshot = @(Get-M365AdminNotification @Options)
            $snapshot.Count | Should -Be 1
            $payload = $snapshot[0]
            if ($Options.RawJson) {
                $payload | Should -BeOfType [string]
                $payload = ConvertFrom-Json -InputObject $payload -DateKind String
            }
            $payload.PSTypeNames | Should -Not -Contain 'M365Admin.Notification'
            ConvertTo-Json -InputObject $payload -Compress | Should -BeExactly $content
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
        }

        It 'surfaces a forbidden response after one attempt and restores the session settings' {
            Mock Invoke-WebRequest {
                $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::Forbidden)
                throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('synthetic-private-provider-message', $response)
            }

            { Get-M365AdminNotification } | Should -Throw 'Portal request failed (Get). HTTP 403 (Forbidden).'
            Should -Invoke Invoke-WebRequest -Exactly -Times 1
            Should -Invoke Invoke-M365PortalPostLandingBootstrap -Exactly -Times 0
            $script:m365PortalSession.MaximumRedirection | Should -Be 5
            $script:m365PortalSession.MaximumRetryCount | Should -Be 2
        }
    }
}
