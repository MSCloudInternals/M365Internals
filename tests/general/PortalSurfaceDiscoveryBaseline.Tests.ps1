Describe 'Portal surface discovery baselines' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $build = Join-Path $root 'build'
        $null = New-Item -ItemType Directory -Path $build
        $runner = Join-Path $build 'run-edge-portal-surface-discovery.ps1'
        Copy-Item (Join-Path $PSScriptRoot '../../build/run-edge-portal-surface-discovery.ps1') $runner
        @'
param($OutputPath, $MetadataPath)
New-Item -ItemType Directory -Path (Split-Path -Parent $MetadataPath) -Force | Out-Null
Set-Content -LiteralPath $MetadataPath -Value '{}'
'@ | Set-Content (Join-Path $build 'export-playwright-storage-state.ps1')
        @'
function New-PortalSurfaceDiscoveryPlan {
    param($RepositoryRoot, $PlanIds, $TenantId)
    @{ PlanIds = $PlanIds }
}
function ConvertTo-PortalSurfaceOrderedData {
    param($InputObject)
    $InputObject
}
'@ | Set-Content (Join-Path $build 'PortalSurfaceRegistry.ps1')
        'param($SpecPath, $OutputPath)' | Set-Content (Join-Path $build 'run-edge-browser-capture.ps1')
        $output = Join-Path $root 'capture.json'
        $diff = Join-Path $root 'diff.json'
        $tenant = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
        $otherTenant = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'

        function Invoke-FixtureCapture {
            param($TenantId, $Plans, $Paths, $Prefix = '/admin/', $SnapshotPath, [switch]$OmitPlanMetadata)

            $capture = @{
                tenantId = $TenantId
                planIds = $Plans
                trackedPrefixes = @($Prefix)
                routeResults = @(@{
                    name = 'Overview'
                    route = '#/overview'
                    uniqueObservedRequestCount = @($Paths).Count
                    observedRequests = @($Paths | ForEach-Object { @{ method = 'GET'; path = $_ } })
                })
            }
            if ($OmitPlanMetadata) { $capture.Remove('planIds') }
            $capture | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $output
            $parameters = @{ OutputPath = $output; DiffPath = $diff }
            if ($SnapshotPath) { $parameters.SnapshotPath = $SnapshotPath }
            & $runner @parameters
            Get-Content -LiteralPath $diff -Raw | ConvertFrom-Json
        }
    }

    It 'keeps separate baselines and resumes the original scope across intervening captures' {
        $plans = @('settings-browser', 'agent-copilot-browser')
        (Invoke-FixtureCapture $tenant $plans @('/admin/original')).Status | Should -Be 'InitialSnapshot'
        (Invoke-FixtureCapture $tenant @('settings-browser') @('/admin/settings')).Status | Should -Be 'InitialSnapshot'
        (Invoke-FixtureCapture $otherTenant $plans @('/admin/other')).Status | Should -Be 'InitialSnapshot'
        (Invoke-FixtureCapture $tenant $plans @('/admin/other-prefix') '/fd/').Status | Should -Be 'InitialSnapshot'

        $diffResult = Invoke-FixtureCapture $tenant @('agent-copilot-browser', 'settings-browser') @('/admin/updated')
        $diffResult.Status | Should -Be 'Compared'
        $diffResult.AddedRequests.Path | Should -Be '/admin/updated'
        $diffResult.RemovedRequests.Path | Should -Be '/admin/original'
    }

    It 'reports an incomparable explicit baseline without false additions or removals' {
        $custom = Join-Path $root 'custom-snapshot.json'
        $null = Invoke-FixtureCapture $tenant @('settings-browser') @('/admin/original') -SnapshotPath $custom
        $diffResult = Invoke-FixtureCapture $otherTenant @('settings-browser') @('/admin/other') -SnapshotPath $custom
        $diffResult.Status | Should -Be 'IncomparableSnapshots'
        $diffResult.AddedRequests | Should -BeNullOrEmpty
        $diffResult.RemovedRequests | Should -BeNullOrEmpty
    }

    It 'migrates a legacy baseline even when the first new capture has a different scope' {
        $plans = @('settings-browser')
        $null = Invoke-FixtureCapture $tenant $plans @('/admin/legacy')
        $artifacts = Join-Path $root 'TestResults/Artifacts'
        $latest = Join-Path $artifacts 'portal-surface-discovery-snapshot.json'
        $legacy = Get-Content -LiteralPath $latest -Raw | ConvertFrom-Json
        $legacy.PlanIds = 'settings-browser'
        $legacy | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latest
        Remove-Item (Join-Path $artifacts 'portal-surface-discovery-baselines') -Recurse -Force

        (Invoke-FixtureCapture $otherTenant $plans @('/admin/other')).Status | Should -Be 'InitialSnapshot'
        $diffResult = Invoke-FixtureCapture $tenant $plans @('/admin/latest')
        $diffResult.Status | Should -Be 'Compared'
        $diffResult.RemovedRequests.Path | Should -Be '/admin/legacy'
    }

    It 'compares all-plans captures and excludes captures with missing plan metadata' {
        $null = Invoke-FixtureCapture $tenant @() @('/admin/all-plans')
        $unknown = Invoke-FixtureCapture $tenant @() @('/admin/unknown') -OmitPlanMetadata
        $unknown.Status | Should -Be 'IncomparableSnapshots'
        $unknown.RemovedRequests | Should -BeNullOrEmpty

        $diffResult = Invoke-FixtureCapture $tenant @() @('/admin/latest')
        $diffResult.Status | Should -Be 'Compared'
        $diffResult.RemovedRequests.Path | Should -Be '/admin/all-plans'
    }
}
