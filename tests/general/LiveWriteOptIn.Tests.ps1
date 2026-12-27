Describe 'Live write opt-in for <ScriptName>' -ForEach @(
    @{ ScriptName = 'live-discover-settings-write-routes.ps1' }
    @{ ScriptName = 'live-validate-agent-copilot-writes.ps1' }
    @{ ScriptName = 'restore-copilot-pin-policy-baseline.ps1' }
    @{ ScriptName = 'live-validate-settings-write-cmdlets.ps1' }
) {
    BeforeAll {
        $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot "../../build/$ScriptName") -Raw
        # Only accept a switch declaration and a literal throw as the entire executable prefix.
        $pattern = @'
(?sx)\A\s*(?:(?>\#[^\r\n]*|<\#.*?\#>)\s*)*
(?<guard>\[CmdletBinding\(\)\]\s*param\s*\(\s*\[switch\]\$AllowLiveWrites\s*\)\s*
if\s*\(\s*-not\s+\$AllowLiveWrites\s*\)\s*\{\s*throw\s+'[^']*-AllowLiveWrites[^']*'\s*\})
'@
        $prefix = [regex]::Match($source, $pattern)
        $prefix.Success | Should -BeTrue
        $fixture = Join-Path $TestDrive 'guard.ps1'
        Set-Content -LiteralPath $fixture -Value ($prefix.Groups['guard'].Value + "`n" + '$sentinel.Reached = $true')
    }

    It 'throws before the body when omitted' {
        $sentinel = @{ Reached = $false }
        { & $fixture } | Should -Throw '*-AllowLiveWrites*'
        $sentinel.Reached | Should -BeFalse
    }

    It 'throws before the body when explicitly false' {
        $sentinel = @{ Reached = $false }
        { & $fixture -AllowLiveWrites:$false } | Should -Throw '*-AllowLiveWrites*'
        $sentinel.Reached | Should -BeFalse
    }

    It 'reaches the sentinel with explicit opt-in' {
        $sentinel = @{ Reached = $false }
        & $fixture -AllowLiveWrites
        $sentinel.Reached | Should -BeTrue
    }
}

Describe 'Offline Frontier and Copilot policy checks' {
    BeforeAll {
        function Initialize-PolicyFixture {
            param ($Path)

            $name = Split-Path -Leaf $Path

            # Drop the entire setup, including imports, authentication and file logging.
            $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot "../../build/$name") -Raw
            $start = $source.IndexOf('$ErrorActionPreference = ''Stop''')
            $start | Should -BeGreaterThan 0
            $body = $source.Substring($start).
                Replace('Get-M365AdminAgentFrontierAccess', 'Get-FixturePolicy FrontierPolicy').
                Replace('Set-M365AdminAgentFrontierAccess', 'Invoke-FixtureWrite FrontierPolicy').
                Replace('Get-M365AdminCopilotPinPolicy', 'Get-FixturePolicy CopilotPinningPolicy').
                Replace('Set-M365AdminCopilotPinPolicy', 'Invoke-FixtureWrite CopilotPinningPolicy').
                Replace('Start-Sleep -Seconds 5', '# No delay in fixtures')
            $allowed = @(
                'Get-FixturePolicy', 'Invoke-FixtureWrite', 'Add-RunLog', 'ConvertTo-Json',
                'Invoke-PolicyValidation', 'Get-VerifiedPinPolicy', '$Getter', '$Setter', '$validateValue'
            )
            $commands = [scriptblock]::Create($body).Ast.FindAll({
                param ($Node)
                $Node -is [System.Management.Automation.Language.CommandAst]
            }, $true)
            foreach ($command in $commands) {
                if ($command.CommandElements[0].Extent.Text -notin $allowed) {
                    throw 'Unexpected command in offline policy fixture.'
                }
            }
            Set-Content -LiteralPath $Path -Value $body
        }

        $validate = Join-Path $TestDrive 'live-validate-agent-copilot-writes.ps1'
        $restore = Join-Path $TestDrive 'restore-copilot-pin-policy-baseline.ps1'
        Initialize-PolicyFixture $validate
        Initialize-PolicyFixture $restore
    }

    BeforeEach {
        $state = @{
            FrontierPolicy = 0
            CopilotPinningPolicy = 1L
            Reads = [Collections.Generic.List[string]]::new()
            Writes = [Collections.Generic.List[string]]::new()
            Log = [Collections.Generic.List[string]]::new()
            ThrowAt = 0
            OverrideAt = 0
        }

        function Get-FixturePolicy {
            param ($Property, [switch]$Force)

            if (-not $Force) { throw 'Expected a forced read.' }
            $state.Reads.Add($Property)
            if ($state.Reads.Count -eq $state.OverrideAt) { return $state.Response }
            return [pscustomobject]@{ $Property = $state[$Property]; Extra = 'private-payload' }
        }

        function Invoke-FixtureWrite {
            [CmdletBinding(SupportsShouldProcess)]
            [OutputType([string])]
            param ($Property, $Settings)

            if (-not $PSBoundParameters.ContainsKey('Confirm') -or $PSBoundParameters['Confirm'] -or
                $Settings.Count -ne 1 -or -not $Settings.ContainsKey($Property)) {
                throw 'Unexpected write arguments.'
            }
            if (-not $PSCmdlet.ShouldProcess($Property, 'Change synthetic state')) { return }
            $state[$Property] = $Settings[$Property]
            $state.Writes.Add("$Property=$($state[$Property])")
            if ($state.Writes.Count -eq $state.ThrowAt) { throw 'private-service-error' }
            return 'private-write-response'
        }

        function Add-RunLog { param ($Message) $state.Log.Add($Message) }
    }

    It 'rejects a <Case> baseline before writing either policy' -ForEach @(
        @{ Case = 'missing'; Response = @{} }
        @{ Case = 'null'; Response = @{ FrontierPolicy = $null; CopilotPinningPolicy = $null } }
        @{ Case = 'string'; Response = @{ FrontierPolicy = '0'; CopilotPinningPolicy = '1' } }
        @{ Case = 'Boolean'; Response = @{ FrontierPolicy = $false; CopilotPinningPolicy = $true } }
        @{ Case = 'floating-point'; Response = @{ FrontierPolicy = 0.0; CopilotPinningPolicy = 1.0 } }
        @{ Case = 'nonbinary'; Response = @{ FrontierPolicy = 2; CopilotPinningPolicy = -1 } }
    ) {
        $state.Response = $Response
        $state.OverrideAt = 1
        { & $validate } | Should -Throw '*integer baseline*'
        $state.OverrideAt = 2
        { & $restore } | Should -Throw '*integer baseline*'
        $state.Writes.Count | Should -Be 0
        $state.Log.Count | Should -Be 0
    }

    It 'stops before the Copilot write if its own baseline is missing' {
        $state.OverrideAt = 4
        $state.Response = @{}
        { & $validate } | Should -Throw 'CopilotPinningPolicy requires an integer baseline*'
        $state.Writes -join ',' | Should -Be 'FrontierPolicy=1,FrontierPolicy=0'
    }

    It 'attempts Frontier restoration and stops before Copilot on <Case>' -ForEach @(
        @{ Case = 'update mismatch'; Read = 2; Value = 0; Write = 0; Stage = 'update' }
        @{ Case = 'noninteger update'; Read = 2; Value = '1'; Write = 0; Stage = 'update' }
        @{ Case = 'ambiguous update'; Read = 0; Value = $null; Write = 1; Stage = 'update' }
        @{ Case = 'ambiguous update and failed restoration check'; Read = 2; Value = 1; Write = 1; Stage = 'restoration' }
        @{ Case = 'restoration mismatch'; Read = 3; Value = 1; Write = 0; Stage = 'restoration' }
        @{ Case = 'missing restoration'; Read = 3; Value = $null; Write = 0; Stage = 'restoration' }
        @{ Case = 'restoration exception'; Read = 0; Value = $null; Write = 2; Stage = 'restoration' }
    ) {
        $state.OverrideAt = $Read
        $state.Response = @{ FrontierPolicy = $Value }
        $state.ThrowAt = $Write
        { & $validate } | Should -Throw "FrontierPolicy $Stage failed*"
        $state.Writes -join ',' | Should -Be 'FrontierPolicy=1,FrontierPolicy=0'
        $state.Reads.Count | Should -Be $(if ($Write) { 2 } else { 3 })
        $state.Log.Count | Should -Be 0
    }

    It 'checks both changes and restorations with fresh reads and reports only status' {
        $output = & $validate
        $state.Writes -join ',' | Should -Be 'FrontierPolicy=1,FrontierPolicy=0,CopilotPinningPolicy=0,CopilotPinningPolicy=1'
        $state.Reads -join ',' | Should -Be 'FrontierPolicy,FrontierPolicy,FrontierPolicy,CopilotPinningPolicy,CopilotPinningPolicy,CopilotPinningPolicy'
        $state.Log.Count | Should -Be 2
        $state.Log -join ' ' | Should -Not -Match 'private|[01]'
        $output | Should -Not -Match 'private|[01]'
        ($output | ConvertFrom-Json).CopilotVerified | Should -BeTrue
    }

    It 'skips the standalone write when the forced read already verifies the baseline' {
        $null = & $restore
        $state.Reads.Count | Should -Be 1
        $state.Writes.Count | Should -Be 0
    }

    It 'writes only the Copilot baseline and verifies it with a forced read' {
        $state.CopilotPinningPolicy = 0
        $output = & $restore
        $state.Writes -join ',' | Should -Be 'CopilotPinningPolicy=1'
        $state.Reads.Count | Should -Be 2
        $state.Log -join ' ' | Should -Not -Match 'private|[01]'
        $output | Should -Not -Match 'private|[01]'
        ($output | ConvertFrom-Json).CopilotVerified | Should -BeTrue
    }

    It 'fails standalone restoration on <Case>' -ForEach @(
        @{ Case = 'mismatch'; Value = 0; Write = 0 }
        @{ Case = 'string readback'; Value = '1'; Write = 0 }
        @{ Case = 'write exception'; Value = $null; Write = 1 }
    ) {
        $state.CopilotPinningPolicy = 0
        $state.OverrideAt = 2
        $state.Response = @{ CopilotPinningPolicy = $Value }
        $state.ThrowAt = $Write
        { & $restore } | Should -Throw 'Copilot pin policy restoration failed*'
        $state.Writes -join ',' | Should -Be 'CopilotPinningPolicy=1'
        $state.Log.Count | Should -Be 0
    }
}
