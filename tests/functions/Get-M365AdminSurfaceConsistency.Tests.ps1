Describe 'Get-M365AdminSearchSetting' {
    BeforeEach {
        $script:lastSearchPortalCall = $null

        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{} }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastSearchPortalCall = [pscustomobject]@{
                Path = $Path
                CacheKey = $CacheKey
                Method = $Method
                Body = $Body
                Headers = $Headers
            }

            [pscustomobject]@{
                Path = $Path
                Success = $true
            }
        }
    }

    It 'uses the requested QnAs service and filter values in the POST payload' {
        $result = Get-M365AdminSearchSetting -Name Qnas -QnasServiceType 'SharePoint' -QnasFilter 'Draft'

        $script:lastSearchPortalCall.Path | Should -Be '/admin/api/searchadminapi/Qnas'
        $script:lastSearchPortalCall.Method | Should -Be 'Post'
        $body = ConvertFrom-Json -InputObject $script:lastSearchPortalCall.Body
        $body.ServiceType | Should -BeExactly 'SharePoint'
        $body.Filter | Should -BeExactly 'Draft'
        $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($script:lastSearchPortalCall.Body)
        $bodyHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bodyBytes))
        $script:lastSearchPortalCall.CacheKey | Should -BeExactly "M365AdminSearchSetting:Qnas:$bodyHash"
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.Qnas'
    }

    It 'returns actionable guidance for AccountLinking' {
        $result = Get-M365AdminSearchSetting -Name AccountLinking

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.AccountLinking'
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Name | Should -Be 'Account Linking'
        $result.Reason | Should -Be 'InteractiveOnly'
        $result.PortalRoute | Should -Be '#/Settings/EnterpriseMicrosoftRewards'
        $result.DirectReadSupported | Should -BeFalse
        $result.SuggestedAction | Should -Match 'DevTools|browser'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'returns a successful direct Configurations response without requesting inventory' {
        $result = Get-M365AdminSearchSetting -Name Configurations -Force

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.Configurations'
        $result.Path | Should -Be '/admin/api/searchadminapi/configurations'
        $result.Success | Should -BeTrue
        $script:lastSearchPortalCall.CacheKey | Should -Be 'M365AdminSearchSetting:Configurations'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/searchadminapi/configurations' -and $Method -eq 'Get' -and $Force
        }
    }

    It 'falls back to the configuration inventory when the direct configurations endpoint is unavailable' {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 503 (Service Unavailable).'
        } -ParameterFilter {
            $Path -eq '/admin/api/searchadminapi/configurations'
        }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                Settings = @(
                    [pscustomobject]@{
                        SettingName = 'SearchAdminConfigurationBingSetting'
                        TeamContact = 'ExampleSearchTeam'
                        PermissionLevel = 1
                    }
                )
            }
        } -ParameterFilter {
            $Path -eq '/admin/api/searchadminapi/ConfigurationSettings'
        }

        $result = Get-M365AdminSearchSetting -Name Configurations

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.Configurations'
        $result.Status | Should -Be 'Fallback'
        $result.DirectConfigurations.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.DirectConfigurations.Name | Should -Be 'Configurations'
        $result.DirectConfigurations.Reason | Should -Be 'Transient'
        $result.DirectConfigurations.HttpStatusCode | Should -Be 503
        $result.ConfigurationCount | Should -Be 1
        $result.ConfigurationSettings[0].SettingName | Should -Be 'SearchAdminConfigurationBingSetting'
    }

    It 'preserves the direct Configurations failure and inventory with <OutputSwitch>' -ForEach @(
        @{ OutputSwitch = 'Raw' }
        @{ OutputSwitch = 'RawJson' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            throw 'Response status code does not indicate success: 503 (Service Unavailable).'
        } -ParameterFilter {
            $Path -eq '/admin/api/searchadminapi/configurations'
        }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                Settings = @(
                    [pscustomobject]@{
                        SettingName = 'SearchAdminConfigurationBingSetting'
                        TeamContact = 'ExampleSearchTeam'
                        PermissionLevel = 1
                    }
                )
            }
        } -ParameterFilter {
            $Path -eq '/admin/api/searchadminapi/ConfigurationSettings'
        }

        $outputParameters = @{ $OutputSwitch = $true }
        $result = Get-M365AdminSearchSetting -Name Configurations @outputParameters

        if ($OutputSwitch -eq 'RawJson') {
            $result | Should -BeOfType [string]
            $result = ConvertFrom-Json -InputObject $result
        }
        else {
            $result.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.Configurations.Raw'
            $result.DirectConfigurations.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
            $result.ConfigurationSettings.PSObject.TypeNames | Should -Contain 'M365Admin.SearchSetting.ConfigurationSettings'
        }

        $result.DirectConfigurations.Reason | Should -Be 'Transient'
        $result.DirectConfigurations.HttpStatusCode | Should -Be 503
        $result.ConfigurationSettings.Settings[0].SettingName | Should -Be 'SearchAdminConfigurationBingSetting'
    }

    Context 'when neither Configurations route returns usable data' {
        BeforeDiscovery {
            $failureCases = foreach ($output in 'Default', 'Raw', 'RawJson') {
                foreach ($inventory in 'HTTP failure', 'null body', 'empty settings', 'missing settings', 'malformed settings') {
                    @{ Output = $output; Inventory = $inventory }
                }
            }
        }

        BeforeEach {
            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                throw 'Failed to retrieve M365 admin portal data for the requested endpoint. HTTP 503 (ServiceUnavailable).'
            } -ParameterFilter {
                $Path -ceq '/admin/api/searchadminapi/configurations'
            }

            Mock -ModuleName M365Internals Get-M365AdminPortalData {
                switch ($Inventory) {
                    'HTTP failure' { throw 'HTTP 403 (Forbidden). Provider response body must not appear in output.' }
                    'null body' { return $null }
                    'empty settings' { [pscustomobject]@{ Settings = @() } }
                    'missing settings' { [pscustomobject]@{ Success = $true } }
                    'malformed settings' { [pscustomobject]@{ Settings = @($null, 'invalid', [pscustomobject]@{ SettingName = ' ' }) } }
                }
            } -ParameterFilter {
                $Path -ceq '/admin/api/searchadminapi/ConfigurationSettings'
            }
        }

        It 'preserves diagnostics in <Output> output when inventory returns <Inventory>' -ForEach $failureCases {
            $outputParameters = @{}
            if ($Output -ne 'Default') {
                $outputParameters[$Output] = $true
            }

            $result = Get-M365AdminSearchSetting -Name Configurations -Force -ErrorAction Stop @outputParameters
            if ($Output -eq 'RawJson') {
                $result | Should -BeOfType [string]
                $result = ConvertFrom-Json -InputObject $result
            }

            $direct = if ($Output -eq 'Default') { $result } else { $result.DirectConfigurations }
            $direct.Name | Should -Be 'Configurations'
            $direct.Status | Should -Be 'Unavailable'
            $direct.Reason | Should -Be 'Transient'
            $direct.HttpStatusCode | Should -Be 503
            $direct.Error | Should -Be 'HTTP 503 (ServiceUnavailable).'
            if ($Output -ne 'RawJson') {
                $direct.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
            }

            $fallback = $result.ConfigurationSettings
            $fallback.Name | Should -Be 'ConfigurationSettings'
            $fallback.Status | Should -Be 'Unavailable'
            if ($Inventory -eq 'HTTP failure') {
                $fallback.Reason | Should -Be 'AccessDenied'
                $fallback.HttpStatusCode | Should -Be 403
                $fallback.Error | Should -Be 'HTTP 403 (Forbidden).'
            }
            else {
                $fallback.Reason | Should -Be 'InvalidPayload'
                $fallback.HttpStatusCode | Should -BeNullOrEmpty
                $fallback.Description | Should -Match 'no usable settings'
            }

            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Path -ceq '/admin/api/searchadminapi/ConfigurationSettings' -and $Method -eq 'Get' -and $Force
            }
        }
    }
}

Describe 'Get-M365AdminPayAsYouGoService' {
    It 'describes the known telemetry route and next discovery step' {
        $result = Get-M365AdminPayAsYouGoService -Name Telemetry

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.PayAsYouGoService.Telemetry'
        $result.PSObject.TypeNames | Should -Contain 'M365Admin.UnavailableResult'
        $result.Name | Should -Be 'Telemetry'
        $result.RequestMethod | Should -Be 'Post'
        $result.RequestPath | Should -Be '/admin/api/km/setting/telemetry'
        $result.ObservedStatusCode | Should -Be 204
        $result.RequestBodyCaptured | Should -BeFalse
        $result.SuggestedAction | Should -Match 'DevTools|browser'
    }
}

Describe 'Get-M365AdminBrandCenterSetting' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminAccessToken {
            [pscustomobject]@{
                Token = 'sharepoint-token'
            }
        }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            switch ($Path) {
                '/_api/spo.tenant/GetBrandCenterConfiguration' {
                    [pscustomobject]@{
                        IsBrandingEnabled = $true
                    }
                }
                "/_api/GroupSiteManager/GetValidSiteUrlFromAlias?alias='BrandGuide'&managedPath='sites'" {
                    [pscustomobject]@{
                        ValidSiteUrl = 'https://contoso.sharepoint.com/sites/BrandGuide'
                    }
                }
                default {
                    throw "Unexpected path: $Path"
                }
            }
        }
    }

    It 'returns typed Brand center bundle data by default' {
        $result = Get-M365AdminBrandCenterSetting

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.BrandCenterSetting'
        $result.Configuration.PSObject.TypeNames | Should -Contain 'M365Admin.BrandCenterSetting.Configuration'
        $result.Configuration.ItemName | Should -Be 'Configuration'
        $result.SiteUrl.PSObject.TypeNames | Should -Contain 'M365Admin.BrandCenterSetting.SiteUrl'
        $result.SiteUrl.Endpoint | Should -Be "/_api/GroupSiteManager/GetValidSiteUrlFromAlias?alias='BrandGuide'&managedPath='sites'"
        $result.SiteUrl.ValidSiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/BrandGuide'
    }

    It 'returns raw Brand center payloads in raw mode' {
        $result = Get-M365AdminBrandCenterSetting -Raw

        $result.Configuration.IsBrandingEnabled | Should -BeTrue
        $result.SiteUrl.ValidSiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/BrandGuide'
    }

    It 'returns typed Brand center leaf data by name' {
        $result = Get-M365AdminBrandCenterSetting -Name SiteUrl

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.BrandCenterSetting.SiteUrl'
        $result.ItemName | Should -Be 'SiteUrl'
        $result.Endpoint | Should -Be "/_api/GroupSiteManager/GetValidSiteUrlFromAlias?alias='BrandGuide'&managedPath='sites'"
        $result.ValidSiteUrl | Should -Be 'https://contoso.sharepoint.com/sites/BrandGuide'
    }
}

Describe 'Get-M365AdminTenantSetting' {
    It 'reads <View> with a consistent cache key and preserves the payload across output modes' -ForEach @(
        @{
            View = 'AdminDashboardTenantSettings'
            Endpoint = '/admin/api/admindashboard/tenantsettings'
            Response = '{"HasSeenMarketplaceLeftNav":0,"HasUpgradedToBusinessStandard":1}'
        }
        @{
            View = 'HasObjectsWithDirSyncErrors'
            Endpoint = '/admin/api/DirsyncManagement/hasobjectswithdirsyncerrors'
            Response = 'false'
        }
        @{
            View = 'DirectorySyncManagement'
            Endpoint = '/admin/api/DirsyncManagement/manage'
            Response = '{"IsDirSyncEnabled":true,"IsSyncNormal":false,"Warnings":[],"Links":["help"]}'
        }
        @{
            View = 'UnifiedStorageQuotaEligibility'
            Endpoint = '/_api/v2.1/unifiedStorageQuotaEligible'
            Response = '{"@odata.context":"quota","isEligible":true,"isOverQuota":false}'
        }
    ) {
        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{ Profile = $Context } }
        Mock -ModuleName M365Internals Get-M365AdminPortalData { ConvertFrom-Json -InputObject $Response }

        $typed = Get-M365AdminTenantSetting -Name $View.ToLowerInvariant() -Force
        $raw = Get-M365AdminTenantSetting -Name $View -Raw
        $json = Get-M365AdminTenantSetting -Name $View -RawJson

        $typed.PSObject.TypeNames[0] | Should -BeExactly "M365Admin.TenantSetting.$View"
        $typed.ItemName | Should -BeExactly $View
        $typed.Endpoint | Should -BeExactly $Endpoint
        switch ($View) {
            'AdminDashboardTenantSettings' { $typed.HasSeenMarketplaceLeftNav | Should -Be 0 }
            'HasObjectsWithDirSyncErrors' {
                $typed.Value | Should -BeOfType ([bool])
                $typed.Value | Should -BeFalse
            }
            'DirectorySyncManagement' {
                $typed.IsDirSyncEnabled | Should -BeTrue
                ($typed.Warnings -is [array]) | Should -BeTrue
                ($typed.Links -is [array]) | Should -BeTrue
            }
            'UnifiedStorageQuotaEligibility' {
                $typed.isEligible | Should -BeTrue
                $typed.isOverQuota | Should -BeFalse
                Should -Invoke Get-M365PortalContextHeaders -ModuleName M365Internals -Times 0 -Exactly
            }
        }
        foreach ($payload in $typed.RawData, $raw, (ConvertFrom-Json -InputObject $json)) {
            ConvertTo-Json -InputObject $payload -Compress | Should -BeExactly $Response
        }

        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Method -eq 'Get' -and $Path -ceq $Endpoint -and $null -eq $Body -and
            $CacheKey -ceq "M365AdminTenantSetting:$View" -and $PreserveJsonArray -and
            (($View -eq 'AdminDashboardTenantSettings' -and $Headers.Profile -eq 'Homepage') -or
             ($View -ne 'AdminDashboardTenantSettings' -and $null -eq $Headers))
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force }
    }

    It 'retains a <Size>-item array in the typed, raw and JSON views' -ForEach @(
        @{ Size = 0; Response = '[]' }
        @{ Size = 1; Response = '[{"IsSyncNormal":false}]' }
    ) {
        Mock -ModuleName M365Internals Get-M365AdminPortalData { ConvertFrom-Json -InputObject $Response -NoEnumerate }

        $typed = Get-M365AdminTenantSetting -Name DirectorySyncManagement
        $raw = Get-M365AdminTenantSetting -Name DirectorySyncManagement -Raw
        $json = Get-M365AdminTenantSetting -Name DirectorySyncManagement -RawJson
        foreach ($payload in $typed.Items, $typed.RawData, $raw, (ConvertFrom-Json -InputObject $json -NoEnumerate)) {
            ($payload -is [array]) | Should -BeTrue
            $payload.Count | Should -Be $Size
        }
    }
}

Describe 'Get-M365AdminSecuritySetting CloudAppDiscoveryUploadedStreams' {
    It 'preserves the first page with <Count> feeds in all output modes' -ForEach @(
        @{ Count = 0; Feeds = @() }
        @{ Count = 1; Feeds = @([pscustomobject]@{ displayName = 'Example'; lastDataReceivedDateTime = $null; logFileCount = 0 }) }
        @{ Count = 2; Feeds = @(
            [pscustomobject]@{ displayName = 'First'; lastDataReceivedDateTime = '2026-01-02T12:00:00Z' }
            [pscustomobject]@{ displayName = 'Second'; lastDataReceivedDateTime = $null }
        ) }
    ) {
        $page = [pscustomobject]@{
            '@odata.context' = 'fixture'
            value = $Feeds
            '@odata.nextLink' = 'https://example.invalid/next'
            Extra = $false
        }
        $expectedJson = ConvertTo-Json -InputObject $page -Depth 30
        Mock -ModuleName M365Internals Get-M365AdminPortalData { $page }

        $typed = Get-M365AdminSecuritySetting -Name cloudappdiscoveryuploadedstreams -Force
        $raw = Get-M365AdminSecuritySetting -Name CloudAppDiscoveryUploadedStreams -Raw
        $json = Get-M365AdminSecuritySetting -Name CloudAppDiscoveryUploadedStreams -RawJson

        $typeName = 'M365Admin.SecuritySetting.CloudAppDiscoveryUploadedStreams'
        $typed.PSObject.TypeNames[0] | Should -BeExactly $typeName
        $raw.PSObject.TypeNames | Should -Not -Contain $typeName
        foreach ($payload in $typed, $raw) {
            ($payload.value -is [array]) | Should -BeTrue
            $payload.value.Count | Should -Be $Count
            ConvertTo-Json -InputObject $payload -Depth 30 | Should -BeExactly $expectedJson
        }
        $json | Should -BeExactly $expectedJson
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 3 -Exactly -ParameterFilter {
            $Path -ceq '/fd/MsGraph/beta/security/dataDiscovery/cloudAppDiscovery/uploadedStreams' -and
            $Method -eq 'Get' -and $null -eq $Body -and $null -eq $Headers -and
            $CacheKey -ceq 'M365AdminSecuritySetting:CloudAppDiscoveryUploadedStreams'
        }
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { $Force }
    }

    It 'rejects the read-only name during setter parameter validation' {
        Mock -ModuleName M365Internals Get-M365AdminSettingsWriteContext { throw 'Unexpected write context' }
        { Set-M365AdminSecuritySetting -Name CloudAppDiscoveryUploadedStreams -Settings @{} -WhatIf -ErrorAction Stop } |
            Should -Throw -ErrorId 'ParameterArgumentValidationError,Set-M365AdminSecuritySetting'
        Should -Invoke Get-M365AdminSettingsWriteContext -ModuleName M365Internals -Times 0 -Exactly
    }
}

Describe 'legacy output typing' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalContextHeaders { @{} }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{
                Path = $Path
                Enabled = $true
            }
        }
    }

    It 'adds type names to security settings results' {
        $result = Get-M365AdminSecuritySetting -Name BingDataCollection

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.SecuritySetting.BingDataCollection'
    }

    It 'adds type names to tenant settings results' {
        $result = Get-M365AdminTenantSetting -Name AccountSkus

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.TenantSetting.AccountSkus'
        $result.PSObject.Properties.Name | Should -Be @('Path', 'Enabled')
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '/admin/api/tenant/accountSkus' -and $Method -eq 'Get' -and
            $CacheKey -ceq 'M365AdminTenantSetting:AccountSkus' -and $null -eq $Headers -and
            -not $Force -and -not $PreserveJsonArray
        }
    }

    It 'adds type names to recommendation results' {
        $result = Get-M365AdminRecommendation -Name M365Suggestions

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.Recommendation.M365Suggestions'
    }
}

InModuleScope M365Internals {
    Describe 'portal context header helpers' {
        It 'returns a fresh, exact wire header map for <Context>' -TestCases @(
            @{ Context = 'Homepage'; ExpectedAdminAppRequest = '/homepage'; ExpectedAppId = '050829af-7f24-4897-8f81-732bf47719ad'; ExpectedTargetApp = 'MAC' }
            @{ Context = 'MicrosoftSearch'; ExpectedAdminAppRequest = '/MicrosoftSearch'; ExpectedAppId = '36051945-c7f8-4505-8a9b-23f8ba62271e'; ExpectedTargetApp = 'MAC' }
            @{ Context = 'EnhancedRestore'; ExpectedAdminAppRequest = '/Settings/enhancedRestore'; ExpectedAppId = '08a68b73-8058-4c59-8bd5-7b6833e2af21'; ExpectedTargetApp = 'MAC' }
            @{ Context = 'BrandCenter'; ExpectedAdminAppRequest = '/brandcenter'; ExpectedAppId = '9f8918eb-b2b7-4b90-b5bd-86b38f6d4d23'; ExpectedTargetApp = 'SPO' }
            @{ Context = 'OfficeOnline'; ExpectedAdminAppRequest = '/Settings/Services/:/Settings/L1/OfficeOnline'; ExpectedAppId = '3fda709f-4f6c-4ba7-8da3-b3d031a4d675'; ExpectedTargetApp = 'MAC' }
            @{ Context = 'Viva'; ExpectedAdminAppRequest = '/viva'; ExpectedAppId = '050829af-7f24-4897-8f81-732bf47719ad'; ExpectedTargetApp = 'MAC' }
            @{ Context = 'DataLocation'; ExpectedAdminAppRequest = '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'; ExpectedAppId = $null; ExpectedTargetApp = $null }
        ) {
            $expected = @{
                Accept = 'application/json;odata=minimalmetadata, text/plain, */*'
                'x-edge-shopping-flag' = '1'
                Referer = if ($Context -in 'BrandCenter', 'DataLocation') { 'https://admin.cloud.microsoft/' } else { 'https://admin.cloud.microsoft/?' }
                'x-adminapp-request' = $ExpectedAdminAppRequest
            }
            if ($ExpectedAppId) {
                $expected += @{
                    'Cache-Control' = 'no-cache'
                    Pragma = 'no-cache'
                    'x-ms-mac-appid' = $ExpectedAppId
                    'x-ms-mac-hostingapp' = 'M365AdminPortal'
                    'x-ms-mac-target-app' = $ExpectedTargetApp
                    'x-ms-mac-version' = 'host-mac_2026.4.2.8'
                }
            }

            $first = Get-M365PortalContextHeaders -Context $Context
            $first.ContainsKey('AjaxSessionKey') | Should -BeFalse
            $first['ACCEPT'] = 'changed'
            foreach ($ajax in '', '  ', 'fixture') {
                if ($ajax -eq 'fixture') { $expected.AjaxSessionKey = $ajax }
                $headers = Get-M365PortalContextHeaders -Context $Context -AjaxSessionKey $ajax
                ($headers.Keys | Sort-Object) | Should -BeExactly ($expected.Keys | Sort-Object)
                foreach ($key in $expected.Keys) {
                    $headers[$key] | Should -BeExactly $expected[$key] -Because $key
                }
            }
        }

        It 'maps <AdminAppRequest> to <ExpectedContext>' -TestCases @(
            @{ AdminAppRequest = '/homepage'; ExpectedContext = 'Homepage' }
            @{ AdminAppRequest = '/MicrosoftSearch'; ExpectedContext = 'MicrosoftSearch' }
            @{ AdminAppRequest = '/Settings/enhancedRestore'; ExpectedContext = 'EnhancedRestore' }
            @{ AdminAppRequest = '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'; ExpectedContext = 'DataLocation' }
            @{ AdminAppRequest = '/brandcenter'; ExpectedContext = 'BrandCenter' }
            @{ AdminAppRequest = '/Settings/Services/:/Settings/L1/OfficeOnline'; ExpectedContext = 'OfficeOnline' }
            @{ AdminAppRequest = '/viva'; ExpectedContext = 'Viva' }
            @{ AdminAppRequest = '/unknown'; ExpectedContext = 'Homepage' }
        ) {
            param (
                $AdminAppRequest,
                $ExpectedContext
            )

            Resolve-M365PortalRequestContext -AdminAppRequest $AdminAppRequest | Should -Be $ExpectedContext
        }
    }
}

Describe 'surface-specific portal headers' {
    It 'uses Brand center headers and SharePoint authorization for Brand center reads' {
        $script:lastBrandCenterPortalCall = $null

        Mock -ModuleName M365Internals Get-M365AdminAccessToken {
            [pscustomobject]@{
                Token = 'sharepoint-token'
            }
        }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastBrandCenterPortalCall = [pscustomobject]@{
                Path = $Path
                Headers = $Headers
            }

            [pscustomobject]@{}
        }

        Get-M365AdminBrandCenterSetting -Name Configuration | Out-Null

        $script:lastBrandCenterPortalCall.Path | Should -Be '/_api/spo.tenant/GetBrandCenterConfiguration'
        $script:lastBrandCenterPortalCall.Headers.'x-adminapp-request' | Should -Be '/brandcenter'
        $script:lastBrandCenterPortalCall.Headers.'x-ms-mac-appid' | Should -Be '9f8918eb-b2b7-4b90-b5bd-86b38f6d4d23'
        $script:lastBrandCenterPortalCall.Headers.'x-ms-mac-target-app' | Should -Be 'SPO'
        $script:lastBrandCenterPortalCall.Headers.Authorization | Should -Be 'Bearer sharepoint-token'
        Should -Invoke Get-M365AdminAccessToken -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $TokenType -eq 'SharePoint' -and $AdminAppRequest -eq '/brandcenter'
        }
    }

    It 'uses the EnhancedRestore portal context for <Name>' -TestCases @(
        @{ Name = 'BillingFeature'; ExpectedPath = "/_api/v2.1/billingFeatures('M365Backup')" }
        @{ Name = 'AzureSubscriptions'; ExpectedPath = '/admin/api/syntexbilling/azureSubscriptions' }
        @{ Name = 'EnhancedRestoreFeature'; ExpectedPath = '/fd/enhancedRestorev2/v1/featureSetting' }
    ) {
        param (
            $Name,
            $ExpectedPath
        )

        $script:lastBackupPortalCall = $null

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastBackupPortalCall = [pscustomobject]@{
                Path = $Path
                Headers = $Headers
            }

            [pscustomobject]@{
                value = @()
            }
        }

        Mock -ModuleName M365Internals Get-M365AdminEnhancedRestoreStatus {
            [pscustomobject]@{
                Status = 'Captured'
            }
        }

        Get-M365AdminMicrosoft365BackupSetting -Name $Name | Out-Null

        $script:lastBackupPortalCall.Path | Should -Be $ExpectedPath
        $script:lastBackupPortalCall.Headers.'x-adminapp-request' | Should -Be '/Settings/enhancedRestore'
        $script:lastBackupPortalCall.Headers.'x-ms-mac-appid' | Should -Be '08a68b73-8058-4c59-8bd5-7b6833e2af21'
        $script:lastBackupPortalCall.Headers.'x-ms-mac-target-app' | Should -Be 'MAC'
    }

    It 'uses the DataLocation portal context for company data location reads' {
        $script:dataLocationCalls = @()

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:dataLocationCalls += [pscustomobject]@{
                Path = $Path
                Headers = $Headers
            }

            [pscustomobject]@{}
        }

        Get-M365AdminCompanySetting -Name DataLocation | Out-Null

        $script:dataLocationCalls | Should -HaveCount 2
        @($script:dataLocationCalls.Path) | Should -Contain '/admin/api/tenant/datalocationandcommitments'
        @($script:dataLocationCalls.Path) | Should -Contain '/admin/api/tenant/localdatalocation'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter {
            $Headers.Referer -eq 'https://admin.cloud.microsoft/' -and
            $Headers.'x-adminapp-request' -eq '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'
        }
    }

    It 'uses the DataLocation portal context for <Name>' -TestCases @(
        @{ Name = 'DataLocationAndCommitments'; ExpectedPath = '/admin/api/tenant/datalocationandcommitments' }
        @{ Name = 'LocalDataLocation'; ExpectedPath = '/admin/api/tenant/localdatalocation' }
    ) {
        param (
            $Name,
            $ExpectedPath
        )

        $script:lastTenantDataLocationCall = $null

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastTenantDataLocationCall = [pscustomobject]@{
                Path = $Path
                Headers = $Headers
            }

            [pscustomobject]@{}
        }

        Get-M365AdminTenantSetting -Name $Name | Out-Null

        $script:lastTenantDataLocationCall.Path | Should -Be $ExpectedPath
        $script:lastTenantDataLocationCall.Headers.Referer | Should -Be 'https://admin.cloud.microsoft/'
        $script:lastTenantDataLocationCall.Headers.'x-adminapp-request' | Should -Be '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'
    }

    It 'uses the DataLocation portal context for pay-as-you-go data location reads' {
        $script:lastPayGoDataLocationCall = $null

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $script:lastPayGoDataLocationCall = [pscustomobject]@{
                Path = $Path
                Headers = $Headers
            }

            [pscustomobject]@{}
        }

        Get-M365AdminPayAsYouGoService -Name DataLocationAndCommitments | Out-Null

        $script:lastPayGoDataLocationCall.Path | Should -Be '/admin/api/tenant/datalocationandcommitments'
        $script:lastPayGoDataLocationCall.Headers.Referer | Should -Be 'https://admin.cloud.microsoft/'
        $script:lastPayGoDataLocationCall.Headers.'x-adminapp-request' | Should -Be '/Settings/OrganizationProfile/:/Settings/L1/DataLocation'
    }
}