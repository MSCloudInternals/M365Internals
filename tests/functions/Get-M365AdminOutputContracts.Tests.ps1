Describe 'typed output contract coverage' {
    It 'ensures public getters using Resolve-M365AdminOutput also use typed output helpers' {
        $moduleRoot = (Resolve-Path (Join-Path (Join-Path $global:testroot '..') 'M365Internals')).Path
        $publicFunctionPath = Join-Path $moduleRoot 'functions'
        $outliers = foreach ($file in Get-ChildItem -Path $publicFunctionPath -Filter '*.ps1' -File) {
            $content = Get-Content -Path $file.FullName -Raw
            if ($content -match 'Resolve-M365AdminOutput' -and $content -notmatch 'Add-M365TypeName|ConvertTo-M365AdminResult|New-M365AdminResultBundle') {
                $file.BaseName
            }
        }

        @($outliers) | Should -BeNullOrEmpty
    }
}

Describe 'Get-M365AdminPartnerRelationship output contracts' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Partner = 'DAP' }
        } -ParameterFilter { $Path -like '*partnerType=DAP' }

        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Partner = 'GDAP' }
        } -ParameterFilter { $Path -like '*partnerType=GDAP' }
    }

    It 'keeps typed default and leaf results' {
        $result = Get-M365AdminPartnerRelationship

        $result.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerRelationship'
        $result.DAP.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerClient.DAP'
        $result.GDAP.PSObject.TypeNames | Should -Contain 'M365Admin.PartnerClient.GDAP'
        (Get-M365AdminPartnerRelationship -Name GDAP -Raw).Partner | Should -Be 'GDAP'
    }

    It 'returns the two underlying payloads with <OutputSwitch>' -ForEach @(
        @{ OutputSwitch = 'Raw' }
        @{ OutputSwitch = 'RawJson' }
    ) {
        $outputArguments = @{ $OutputSwitch = $true }
        $result = Get-M365AdminPartnerRelationship -Force @outputArguments
        if ($OutputSwitch -eq 'RawJson') {
            $result = $result | ConvertFrom-Json
        }

        $result.DAP.PSObject.Properties.Name | Should -Be 'Partner'
        $result.DAP.Partner | Should -Be 'DAP'
        $result.GDAP.PSObject.Properties.Name | Should -Be 'Partner'
        $result.GDAP.Partner | Should -Be 'GDAP'
        Should -Invoke Get-M365AdminPortalData -ModuleName M365Internals -Times 2 -Exactly -ParameterFilter { $Force }
    }
}
