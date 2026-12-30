Describe 'Compare M365 admin spec coverage' {
    BeforeAll {
        $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        . (Join-Path $repoRoot 'build/Compare-M365AdminSpecCoverage.ps1')
        $specRoot = Join-Path $repoRoot 'tests/fixtures/m365-admin-spec-sample'
        $artifactRoot = Join-Path $TestDrive 'artifacts'
        $comparison = Compare-M365AdminSpecCoverage -RepositoryRoot $repoRoot -SpecRoot $specRoot -OutputDirectory $artifactRoot
        $rows = @{}
        foreach ($row in $comparison.Details) { $rows[$row.OperationId] = $row }
    }

    It 'keeps the spec alias and names the actual <Verb> command for <Setting>' -ForEach @(
        @{ Verb = 'Get'; Setting = 'OfficeOnTheWeb'; Target = 'officeonline'; Source = 'CanonicalPath' }
        @{ Verb = 'Set'; Setting = 'OfficeOnTheWeb'; Target = 'officeonline'; Source = 'CanonicalPath' }
        @{ Verb = 'Get'; Setting = 'MicrosoftLoop'; Target = 'looppolicy'; Source = 'SettingName' }
        @{ Verb = 'Set'; Setting = 'MicrosoftLoop'; Target = 'looppolicy'; Source = 'SettingName' }
    ) {
        $row = $rows["AppSettings.$Verb$Setting"]
        $row.CoverageStatus | Should -Be 'Alias'
        $row.AliasSource | Should -Be $Source
        $row.MatchedPathTemplate | Should -Be "/admin/api/settings/apps/$Target"
        $row.MappedCmdlets | Should -Be @("$Verb-M365AdminAppSetting")
    }

    It 'keeps alias metadata without claiming coverage for <Id>' -ForEach @(
        @{ Id = 'AppSettings.SetLegacyBriefing'; Target = 'briefing'; Status = 'MethodDrift' }
        @{ Id = 'AppSettings.GetRetired'; Target = 'unmapped'; Status = 'MissingFromRegistryAndCode' }
    ) {
        $row = $rows[$Id]
        $row.AliasSource | Should -Be 'CanonicalPath'
        $row.CanonicalPath | Should -Be "/admin/api/settings/apps/$Target"
        $row.MatchedPathTemplate | Should -Be $row.CanonicalPath
        $row.CoverageStatus | Should -Be $Status
        $row.MappedCmdlets | Should -HaveCount 0
        $comparison.HighConfidenceMissing.OperationId | Should -Not -Contain $Id
    }

    It 'preserves nodoc canonical paths, self references and registry evidence' {
        $office = $rows['AppSettings.GetOfficeOnTheWeb']
        $office.PathTemplate | Should -Be '/admin/api/settings/apps/officeontheweb'
        $office.EffectivePathTemplate | Should -Be '/admin/api/settings/apps/officeonline'
        $office.RegistrySources | Should -Contain 'PlaywrightPlan:OfficeOnline:Get'
        $rows['AppSettings.SetOfficeOnline'].CoverageStatus | Should -Be 'Implemented'
        $rows['AppSettings.GetMicrosoftLoop'].EffectivePathTemplate | Should -Be '/admin/api/settings/apps/MicrosoftLoop'
    }

    It 'does not extend GET-only <_> to POST' -ForEach 'Briefing', 'M365Groups' {
        $rows["AppSettings.Get$_"].MappedCmdlets | Should -Be @('Get-M365AdminAppSetting')
        $rows["AppSettings.Set$_"].CoverageStatus | Should -Be 'MethodDrift'
        $rows["AppSettings.Set$_"].MappedCmdlets | Should -HaveCount 0
    }

    It 'classifies <Id> as <Kind> with <Status> evidence' -ForEach @(
        @{ Id = 'UsersGroups.ListUsers'; Kind = 'ReadPost'; Status = 'Implemented' }
        @{ Id = 'UsersGroups.GetList'; Kind = 'Read'; Status = 'MethodDrift' }
        @{ Id = 'UsersGroups.SaveCommonDVPreferences'; Kind = 'Mutation'; Status = 'MissingFromRegistryAndCode' }
        @{ Id = 'GraphProxy.Batch'; Kind = 'Unknown'; Status = 'RouteReferenceOnly' }
        @{ Id = 'Sample.Lookup'; Kind = 'ReadPost'; Status = 'MissingFromRegistryAndCode' }
        @{ Id = 'Sample.Analyze'; Kind = 'Unknown'; Status = 'MissingFromRegistryAndCode' }
        @{ Id = 'Sample.GetParent'; Kind = 'Read'; Status = 'MissingFromRegistryAndCode' }
        @{ Id = 'SecuritySettings.UpdateActivityTimeout'; Kind = 'Mutation'; Status = 'ProposedWriteOnly' }
        @{ Id = 'CompanySettings.SetTheme'; Kind = 'Mutation'; Status = 'Implemented' }
        @{ Id = 'CompanySettings.PostTheme'; Kind = 'Unknown'; Status = 'ProposedWriteOnly' }
    ) {
        $rows[$Id].OperationKind | Should -Be $Kind
        $rows[$Id].CoverageStatus | Should -Be $Status
        if ($Status -ne 'Implemented') { $rows[$Id].MappedCmdlets | Should -HaveCount 0 }
    }

    It 'records complementary evidence and multiple actual setters without counting the probes' {
        $rows['UsersGroups.ListUsers'].MappingSources | Should -Contain 'CmdletApiMapping:Get-M365AdminUserSetting'
        $rows['Agents.SetFrontierAccess'].MappingSources | Should -Contain 'CmdletOperation:Set-M365AdminAgentFrontierAccess'
        $rows['AppSettings.SetStore'].MappedCmdlets | Should -Be @('Set-M365AdminAppSetting', 'Set-M365AdminUserOwnedAppSetting')
        $rows['SecuritySettings.SetGuestUserPolicy'].MappedCmdlets | Should -Be @('Set-M365AdminMicrosoft365GroupSetting', 'Set-M365AdminSecuritySetting')
        $rows['Billing.GetPermissions'].MappedCmdlets | Should -Be @('Get-M365AdminMicrosoft365BackupSetting')
    }

    It 'exposes paired raw switches on every getter except local connection status' {
        $inventory = Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $repoRoot -CommandAsts @{}
        $getters = $inventory.Where({ $_.Verb -eq 'Get' })
        $inventory.Count | Should -Be 81
        $getters.Count | Should -Be 60
        $getters.Where({ $_.HasForce }).Count | Should -Be 53
        $getters.Where({ $_.HasRaw -and $_.HasRawJson }).Count | Should -Be 59
        $getters.Where({ -not $_.HasRaw -and -not $_.HasRawJson }).Cmdlet | Should -BeExactly 'Get-M365PortalConnectionStatus'
    }

    It 'attributes metadata and settings requests to their public commands and keeps writes method-specific' {
        $commands = @{}
        $inventory = Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $repoRoot -CommandAsts $commands
        $expected = @{
            '/admin/api/coordinatedbootstrap/shellinfo' = @('Get Get-M365AdminShellInfo')
            '/adminportal/home/ClassicModernAdminDataStream?ref=/homepage' = @('Get Get-M365AdminHomeData')
            '/admin/api/tenant/accountSkus' = @('Get Get-M365AdminTenantSetting', 'Get Get-M365AdminVivaSetting')
            '/admin/api/viva/modules' = @('Get Get-M365AdminVivaSetting')
            '/fd/purview/apiproxy/cpm/v1.0/Tenant/AIBaselineSummary' = @('Get Get-M365AdminCopilotOverview', 'Get Get-M365AdminCopilotSetting')
            '/admin/api/Settings/company/theme/v2' = @('Get Get-M365AdminCompanySetting', 'Put Set-M365AdminCompanySetting')
            '/admin/api/Settings/company/helpdesk' = @('Get Get-M365AdminCompanySetting', 'Post Set-M365AdminCompanySetting')
            '/admin/api/Settings/company/profile' = @('Get Get-M365AdminCompanySetting', 'Post Set-M365AdminCompanySetting')
            '/admin/api/settings/security/activitybasedtimeout' = @('Get Get-M365AdminSecuritySetting')
            '/fd/peopleadminservice/{0}/profilecard/properties' = @('Get Get-M365AdminPeopleSetting')
            '/fd/peopleadminservice/{0}/connectorProperties' = @('Get Get-M365AdminPeopleSetting')
            '/fd/peopleadminservice/{0}/settings/pronouns' = @(
                'Get Get-M365AdminPeopleSetting', 'Get Get-M365AdminSecuritySetting'
                'Patch Set-M365AdminPeopleSetting', 'Patch Set-M365AdminSecuritySetting'
            )
        }
        $requests = Get-M365AdminSpecCoverageRoutes $repoRoot $commands $inventory | Where-Object Source -eq 'Request'
        foreach ($path in $expected.Keys) {
            $actual = $requests.Where({ $_.PathTemplate -eq $path }) |
                ForEach-Object { "$($_.Method) $($_.RequestName)" } | Sort-Object -Unique
            @($actual) | Should -Be $expected[$path] -Because $path
        }
    }

    It 'keeps fixed browser selectors aligned with the setting paths used by their getters' {
        $commands = @{}
        $inventory = Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $repoRoot -CommandAsts $commands
        $paths = @{}
        foreach ($route in Get-M365AdminSpecCoverageRoutes $repoRoot $commands $inventory) {
            if ($route.Setting -and $route.Method -eq 'Get') {
                $paths["$($route.RequestName)|fixed:$($route.Setting)"] = $route.PathTemplate
            }
        }

        $registry = Import-PortalSurfaceRegistry -RepositoryRoot $repoRoot
        $checked = foreach ($mapping in $registry.CmdletMappingOverrides) {
            $key = "$($mapping.Cmdlet)|$($mapping.Parameters.Name)"
            if (!$paths.ContainsKey($key)) { continue }
            $mapping.ApiUri | Should -BeExactly "https://admin.cloud.microsoft$($paths[$key])" -Because $key
            $key
        }
        $checked | Should -Contain 'Get-M365AdminAppSetting|fixed:OfficeOnline'
    }

    It 'recognizes only the exact settings helpers and statically supported requests' {
        $root = Join-Path $TestDrive 'delegates'
        $null = New-Item -ItemType Directory -Path "$root/M365Internals/functions", "$root/M365Internals/internal/functions" -Force
        "@{ FunctionsToExport = @('Set-M365AdminExample') }" | Set-Content "$root/M365Internals/M365Internals.psd1"
        @'
function Set-M365AdminExample {
    param($DynamicMethod, $Suffix)
    $options = @{ Name = 'Example'; CacheKeyPrefix = 'Example'; UnavailableDescription = 'Unavailable' }
    Get-M365AdminSettingSection -Path '/read' @options
    Get-M365AdminSettingSection -Path '/invalid-post' -Method Post @options
    Get-M365AdminSettingSection -Path '/invalid-get' -Method Get @options
    $invalid = @{ Method = 'Get' }
    Get-M365AdminSettingSection -Path '/invalid-splat' @invalid
    Invoke-M365AdminSettingsWrite -Path '/write' -Method Patch -Body @{} -ExpectedConnection @{} -Readback {}
    Invoke-M365AdminSettingsWrite -Path '/get' -Method Get
    Invoke-M365AdminSettingsWrite -Path '/delete' -Method Delete
    Invoke-M365AdminSettingsWrite -Path '/missing'
    Invoke-M365AdminSettingsWrite -Path '/unknown' -Method $DynamicMethod
    $computed = '/prefix' + $Suffix
    Invoke-M365AdminSettingsWrite -Path $computed -Method Post
    Invoke-M365AdminSettingsWritePreview -Path '/preview' -Method Put
    Get-M365AdminSettingSections -Path '/other'
}
'@ | Set-Content "$root/M365Internals/functions/Set-M365AdminExample.ps1"
        $commands = @{}
        $inventory = Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $root -CommandAsts $commands
        $requests = Get-M365AdminSpecCoverageRoutes $root $commands $inventory |
            Where-Object Source -eq 'Request' | ForEach-Object { "$($_.Method) $($_.PathTemplate)" }
        $requests | Should -Be @('Get /read', 'Patch /write')
    }

    It 'maps the implemented billing model read to its public getter' {
        $row = $rows['Billing.GetBillingModel']
        $row.MatchedPathTemplate | Should -BeExactly '/admin/api/billing/BillingModel'
        $row.CoverageStatus | Should -Be 'Implemented'
        $row.MappedCmdlets | Should -Be @('Get-M365AdminBillingSetting')
    }

    It 'limits the shortlist to concrete reads with a documented response' {
        foreach ($id in 'Sample.GetPending', 'Sample.StartJob', 'AppSettings.GetMicrosoftLoop') {
            $rows[$id].PendingSchema | Should -BeTrue
        }
        $rows['Sample.GetEmpty'].PendingSchema | Should -BeFalse
        $rows['Sample.GetEmpty'].HasResponseSchema | Should -BeFalse
        $rows['Sample.GetSyntheticBillingFlag'].CoverageStatus | Should -Be 'MissingFromRegistryAndCode'
        $comparison.HighConfidenceMissing.OperationId | Should -Be @('Sample.GetSyntheticBillingFlag')
    }

    It 'binds a spaced, reordered Name argument and ignores unrelated methods and computed selectors' {
        $root = Join-Path $TestDrive 'lookups'
        $null = New-Item -ItemType Directory -Path "$root/M365Internals/functions", "$root/M365Internals/internal/functions" -Force
        Copy-Item "$repoRoot/M365Internals/internal/data" "$root/M365Internals/internal" -Recurse
        "@{ FunctionsToExport = @('Set-M365AdminExample') }" | Set-Content "$root/M365Internals/M365Internals.psd1"
        @'
function Set-M365AdminExample {
    param([ValidateSet('CustomThemes', 'Pronouns')]$Name, $TenantId)
    $theme = Get-M365AdminSettingDefinition   -TenantId $TenantId `
        -Name    'CustomThemes'
    $people = Get-M365AdminSettingDefinition -Name Pronouns -TenantId $TenantId
    $dynamic = Get-M365AdminSettingDefinition -Name ($Name.Trim())
    Invoke-M365AdminSettingsWrite -Method $theme.Method -Path $theme.Path
    Invoke-M365AdminSettingsWrite -Method $theme.Method -Path $people.Path
    Invoke-M365AdminSettingsWrite -Method $dynamic.Method -Path $dynamic.Path
}
'@ | Set-Content "$root/M365Internals/functions/Set-M365AdminExample.ps1"
        $commands = @{}
        $inventory = Get-M365AdminSpecCoverageCmdletInventory -RepositoryRoot $root -CommandAsts $commands
        $requests = Get-M365AdminSpecCoverageRoutes $root $commands $inventory | Where-Object Source -eq 'Request'
        $requests | Should -HaveCount 1
        $requests.Method | Should -BeExactly 'Put'
        $requests.PathTemplate | Should -BeExactly '/admin/api/Settings/company/theme/v2'
    }

    It 'uses the actual method from a definition despite stale declarations' {
        $root = Join-Path $TestDrive 'synthetic'
        foreach ($folder in 'M365Internals/functions', 'M365Internals/internal/functions', 'M365Internals/internal/data', 'M365Ray', 'build/metadata', 'docs', 'tests') {
            $null = New-Item -ItemType Directory -Path (Join-Path $root $folder) -Force
        }
        Copy-Item (Join-Path $repoRoot 'build/PortalSurfaceRegistry.ps1') (Join-Path $root 'build')
        "@{ FunctionsToExport = @('Set-M365AdminAppSetting') }" | Set-Content "$root/M365Internals/M365Internals.psd1"
        @'
function Set-M365AdminAppSetting {
    param([ValidateSet('Store')]$Name, $TenantId)
    $definition = Get-M365AdminSettingDefinition   -TenantId $TenantId `
        -Name    $Name
    $request = @{ Path = $definition.Path; Method = $definition.Method }
    Invoke-M365AdminRestMethod @request
    # /admin/api/billing/BillingModel
}
'@ | Set-Content "$root/M365Internals/functions/Set-M365AdminAppSetting.ps1"
        @'
@{
    Definitions = @{ Example = @{ Path = '/admin/api/settings/apps/store'; Method = 'Patch' } }
    Aliases = @{ Store = 'Example' }
}
'@ | Set-Content "$root/M365Internals/internal/data/AdminSettingDefinitions.psd1"
        @'
{"CmdletOperations":[{"Cmdlet":"Set-M365AdminAppSetting","Method":"Post","PathTemplate":"/admin/api/settings/apps/store"}],
 "CmdletMappingOverrides":[{"Cmdlet":"Set-M365AdminAppSetting","Method":"POST","ApiUri":"https://admin.cloud.microsoft/admin/api/settings/apps/store"}],
 "PlaywrightPlans":[],"InteractiveSurfaces":[]}
'@ | Set-Content "$root/build/metadata/portal-surface-registry.json"
        # A stale browser file must not supply evidence for the unrelated billing read.
        '[{"Cmdlet":"Get-M365AdminBillingSetting","Method":"GET","ApiUri":"https://admin.cloud.microsoft/admin/api/billing/BillingModel"}]' |
            Set-Content "$root/M365Ray/CmdletApiMapping.json"
        '/admin/api/billing/BillingModel' | Set-Content "$root/docs/guide.md", "$root/tests/Example.Tests.ps1"
        @'
paths:
  /admin/api/settings/apps/store:
    post:
      operationId: Sample.Stale
    patch:
      operationId: Sample.Real
  /admin/api/billing/BillingModel:
    get:
      operationId: Sample.Unmapped
'@ | Set-Content "$root/sample.yml"
        $sample = Compare-M365AdminSpecCoverage -RepositoryRoot $root -SpecRoot $root -OutputDirectory "$root/out"
        $commands = @{}
        $inventory = Get-M365AdminSpecCoverageCmdletInventory $root $commands
        $mapping = Get-M365AdminSpecCoverageRoutes $root $commands $inventory | Where-Object Source -eq 'CmdletApiMapping'
        $mapping.PathTemplate | Should -BeExactly '/admin/api/settings/apps/store'
        $mapping.Method | Should -BeExactly 'POST'
        ($sample.Details | Where-Object Method -eq 'Patch').MappedCmdlets | Should -Be @('Set-M365AdminAppSetting')
        ($sample.Details | Where-Object Method -eq 'Post').CoverageStatus | Should -Be 'RouteReferenceOnly'
        ($sample.Details | Where-Object Method -eq 'Get').CoverageStatus | Should -Be 'MissingFromRegistryAndCode'
        (Get-Content "$root/out/m365-admin-spec-coverage-high-confidence.json" -Raw).Trim() | Should -Be '[]'
    }

    It 'retains standalone registry records for <Cmdlet> on <Path>' -ForEach @(
        @{ Path = '/admin/api/settings/company/frontier/access'; Method = 'Post'; Cmdlet = 'Set-M365AdminAgentFrontierAccess' }
        @{ Path = '/admin/api/settings/company/copilotpolicy/pin'; Method = 'Post'; Cmdlet = 'Set-M365AdminCopilotPinPolicy' }
        @{ Path = '/admin/api/copilotsettings/CopilotCodeAutoApprove/settinginfo'; Method = 'Get'; Cmdlet = 'Get-M365AdminCopilotSetting' }
        @{ Path = '/admin/api/features/agent365/config'; Method = 'Get'; Cmdlet = 'Get-M365AdminFeature' }
    ) {
        $operations = @($comparison.RegistryOperations | Where-Object { $_.PathTemplate -ceq $Path -and $_.Method -eq $Method })
        $operations | Should -HaveCount 1
        $operations[0].Source | Should -Be 'CmdletOperation'
        $operations[0].RequestName | Should -Be $Cmdlet
    }

    It 'writes summary and array artifacts even for a single shortlisted operation' {
        $prefix = Join-Path $artifactRoot 'm365-admin-spec-coverage'
        (Get-Content "$prefix-summary.json" -Raw | ConvertFrom-Json).HighConfidenceMissingCount | Should -Be 1
        (Get-Content "$prefix-details.json" -Raw | ConvertFrom-Json) | Should -HaveCount $comparison.Details.Count
        (Get-Content "$prefix-high-confidence.json" -Raw).TrimStart() | Should -BeLike '`[*'
    }
}
