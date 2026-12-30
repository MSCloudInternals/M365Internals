Describe 'Full-object admin setting selector parity' {
    BeforeDiscovery {
        function Get-SelectorNameSet ($Command) {
            $attributes = (Get-Command $Command -Module M365Internals -ErrorAction Stop).Parameters['Name'].Attributes
            $names = ($attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] }).ValidValues
            if (-not $names) { throw "$Command -Name is missing its ValidateSet" }
            $names
        }

        # Pin the exceptions so widening a setter or losing a writable alias cannot silently reclassify it.
        $getterOnly = [ordered]@{
            App = 'All', 'Briefing', 'Microsoft365Groups', 'OfficeOnTheWebPolicies', 'TeamsProvisioningCustomization'
            Company = 'All', 'DataLocation', 'KeyboardShortcuts', 'SharePointInternalTenantSettings',
                'SharePointSiteCreationSources', 'SupportIntegration'
            Security = 'ActivityBasedTimeout', 'CloudAppDiscoveryAggregatedAppsDetails',
                'CloudAppDiscoveryUploadedStreams', 'HelpAndSupportQueryCollection',
                'IdleSessionTimeout', 'MicrosoftGraphDataConnectApplications', 'MultiFactorAuth', 'SecuritySettings',
                'SecuritySettingsOptIn', 'SecuritySettingsStatus', 'SelfServicePasswordReset'
            People = 'ConnectorProperties', 'PersonInfoOnProfileCards', 'ProfileCardProperties'
            Microsoft365Group = 'All', 'OwnerlessGroupPolicy'
        }

        $writable = [System.Collections.Generic.List[hashtable]]::new()
        $readOnly = [System.Collections.Generic.List[hashtable]]::new()
        $pairs = [System.Collections.Generic.List[hashtable]]::new()
        foreach ($family in $getterOnly.Keys) {
            $getter = "Get-M365Admin${family}Setting"
            $setter = "Set-M365Admin${family}Setting"
            $getNames = Get-SelectorNameSet $getter
            $setNames = Get-SelectorNameSet $setter
            $excluded = $getNames | Where-Object { $_ -cnotin $setNames }
            $pairs.Add(@{ Setter = $setter; Excluded = $excluded; Expected = $getterOnly[$family] })

            foreach ($selector in $excluded) {
                $readOnly.Add(@{ Setter = $setter; Selector = $selector })
            }
            foreach ($selector in $setNames) {
                $verb = switch ($family) {
                    { $_ -eq 'Company' -and $selector -in 'Theme', 'CustomThemes' } { 'Put' }
                    { $_ -eq 'Security' -and $selector -in 'BaselineSecurityMode', 'SecurityDefaults' } { 'Patch' }
                    { $_ -in 'Security', 'People' -and $selector -in 'NamePronunciation', 'Pronouns' } { 'Patch' }
                    default { 'Post' }
                }
                $writable.Add(@{ Getter = $getter; Setter = $setter; Selector = $selector; Verb = $verb })
            }
        }
    }

    . "$PSScriptRoot/SettingsWriteConnection.ps1"

    BeforeAll {
        # Install unfiltered mocks once, including the lower HTTP boundary for unexpected routes.
        Mock -ModuleName M365Internals Connect-M365Portal { throw 'Unexpected connection attempt' }
        Mock -ModuleName M365Internals Invoke-WebRequest { throw 'Unexpected web request' }
        Mock -ModuleName M365Internals Update-M365PortalConnectionSettings {}
        Mock -ModuleName M365Internals Clear-M365Cache {}

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            $readMethod = if ($Method) { $Method } else { 'Get' }
            $script:calls.Add("Read $readMethod $Path Force=$([bool]$Force) Key=$CacheKey")
            [pscustomobject]@{ Route = $Path; Key = $CacheKey; ReadNumber = $script:calls.Count }
        }
        Mock -ModuleName M365Internals Invoke-M365PortalRequest {
            $script:calls.Add("Baseline $Method $Uri")
            [pscustomobject]@{ Enabled = $false; Existing = 'baseline' }
        }
        Mock -ModuleName M365Internals Invoke-RestMethod {
            $script:calls.Add("Write $Method $Uri")
            $script:payload = ConvertFrom-Json -InputObject $Body
            [pscustomobject]@{ Success = $true }
        }
    }

    BeforeEach {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:payload = $null
    }

    It '<Setter> excludes exactly the known getter-only names' -ForEach $pairs {
        ($Excluded | Sort-Object) | Should -BeExactly ($Expected | Sort-Object)
    }

    It '<Setter> -Name <Selector> rejects binding before any request' -ForEach $readOnly {
        { & $Setter -Name $Selector -Settings @{ Enabled = $true } -Confirm:$false -ErrorAction Stop } |
            Should -Throw -ErrorId "ParameterArgumentValidationError,$Setter"
        $script:calls.Count | Should -Be 0
    }

    It '<Setter> -Name <Selector> matches the fresh getter for baseline, <Verb> and forced PassThru' -ForEach $writable {
        $fresh = & $Getter -Name $Selector -Force -ErrorAction Stop
        $fresh.Route | Should -Not -BeNullOrEmpty
        $result = & $Setter -Name $Selector -Settings @{ Enabled = $true } -Confirm:$false -PassThru -ErrorAction Stop

        $read = "Read Get $($fresh.Route) Force=True Key=$($fresh.Key)"
        $uri = "https://admin.cloud.microsoft$($fresh.Route)"
        $script:calls | Should -BeExactly @($read, "Baseline Get $uri", "Write $Verb $uri", $read)
        if ($Setter -eq 'Set-M365AdminAppSetting') {
            $office = $Selector -in 'OfficeOnline', 'Microsoft365OnTheWeb'
            $expectedHeaders = {
                if (!$office) { return $null -eq $Headers }
                $Headers.'x-adminapp-request' -ceq '/Settings/Services/:/Settings/L1/OfficeOnline' -and
                    $Headers.'x-ms-mac-appid' -ceq '3fda709f-4f6c-4ba7-8da3-b3d031a4d675' -and
                    $Headers.'x-ms-mac-target-app' -ceq 'MAC'
            }
            Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter $expectedHeaders
            Should -Invoke Invoke-M365PortalRequest -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter $expectedHeaders
            Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
                $Headers.'x-adminapp-request' -cne '/Settings/Services/:/Settings/L1/OfficeOnline'
            }
        }
        $script:payload.Existing | Should -BeExactly 'baseline'
        $script:payload.Enabled | Should -BeTrue
        $result.ReadNumber | Should -Be 4 -Because 'PassThru must return the post-write getter result'
    }
}
