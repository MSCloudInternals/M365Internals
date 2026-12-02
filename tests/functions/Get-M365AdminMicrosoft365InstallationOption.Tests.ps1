Describe 'Get-M365AdminMicrosoft365InstallationOption' {
    BeforeEach {
        Mock -ModuleName M365Internals Get-M365PortalTenantId { '00000000-0000-0000-0000-000000000001' }
        Mock -ModuleName M365Internals Get-M365AdminPortalData {
            [pscustomobject]@{ Path = $Path }
        }
    }

    Context '<Name>' -ForEach @(
        @{
            Name = 'DefaultReleaseRule'
            ExpectedPath = '/fd/dms/odata/C2RReleaseRule?$filter=FFN eq 55336b82-a18d-4dd6-b5f6-9e5095c314a6 and IsDefault eq true'
        }
        @{
            Name = 'MecReleaseInfo'
            ExpectedPath = '/fd/dms/odata/C2RReleaseInfo?$filter=ServicingChannel eq ''MEC''&$orderby=ReleaseVersion desc&$top=1'
        }
        @{
            Name = 'SacReleaseInfo'
            ExpectedPath = '/fd/dms/odata/C2RReleaseInfo?$filter=ServicingChannel eq ''SAC''&$orderby=ReleaseVersion desc&$top=1'
        }
        @{
            Name = 'MonthlyReleaseInfo'
            ExpectedPath = '/fd/dms/odata/C2RReleaseInfo?$filter=ServicingChannel eq ''Monthly''&$orderby=ReleaseVersion desc&$top=1'
        }
    ) {
        It 'preserves the literal OData query in the grouped read' {
            $result = Get-M365AdminMicrosoft365InstallationOption -Name All

            $result.$Name.Path | Should -BeExactly $ExpectedPath
        }

        It 'preserves the literal OData query in the leaf read' {
            $result = Get-M365AdminMicrosoft365InstallationOption -Name $Name

            $result.Path | Should -BeExactly $ExpectedPath
        }
    }
}
