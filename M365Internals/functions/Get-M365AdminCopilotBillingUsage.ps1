function Get-M365AdminCopilotBillingUsage {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center Copilot Billing & usage data.

    .DESCRIPTION
        Reads the Copilot > Billing & usage payloads used by the billing policies,
        pay-as-you-go services, and high-usage users tabs. The Personas, ModelPolicies,
        and ConsumptionSummary selections read individual Cost management payloads. All reuses
        successful shared reads within the invocation, including when Force is specified.

    .PARAMETER Name
        The Billing & usage payload or Cost management read to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the underlying leaf payload bundle for the selected page composition when it
        makes sense to do so.

    .PARAMETER RawJson
        Returns the raw Billing & usage payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminCopilotBillingUsage

        Retrieves the primary Copilot Billing & usage payload set.

    .EXAMPLE
        Get-M365AdminCopilotBillingUsage -Raw

        Retrieves the underlying Billing & usage leaf payload bundle instead of the default
        grouped page view.

    .EXAMPLE
        Get-M365AdminCopilotBillingUsage -Name ModelPolicies

        Retrieves the Cost management model policy collection.

    .OUTPUTS
        Object
        Returns the selected Copilot Billing & usage payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('All', 'AzureSubscriptions', 'BillingAccounts', 'BillingPolicies', 'BillingPolicyBudgets', 'ConsumptionSummary', 'HighUsageUsers', 'ModelPolicies', 'PayAsYouGoServices', 'Personas')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $portalOptions = @{ Force = $Force }
        $sharedPayloads = @{}

        function Get-BillingUsageSharedPayload {
            param ([string]$Path, [string]$CacheKey)

            if (-not $sharedPayloads.ContainsKey($Path)) {
                $payload = Get-M365AdminPortalData -Path $Path -CacheKey $CacheKey @portalOptions
                # Leave a null response eligible for another attempt in a later section.
                if ($null -ne $payload) {
                    $sharedPayloads[$Path] = $payload
                }
            }

            return ,$sharedPayloads[$Path]
        }

        function Get-BillingUsageSection {
            param ([string]$Name, [switch]$Raw, [switch]$RawJson)

            switch ($Name) {
                'Personas' {
                    $result = Get-M365AdminPortalData -Path '/admin/api/neptunelicensing/personas' -CacheKey 'M365AdminCopilotBillingUsage:Personas' @portalOptions
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'ModelPolicies' {
                    $result = Get-M365AdminPortalData -Path '/admin/api/neptunelicensing/modelpolicies' -CacheKey 'M365AdminCopilotBillingUsage:ModelPolicies' @portalOptions
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'ConsumptionSummary' {
                    $result = Get-M365AdminPortalData -Path '/admin/api/neptunelicensing/consumption/summary' -CacheKey 'M365AdminCopilotBillingUsage:ConsumptionSummary' @portalOptions
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'BillingPolicies' {
                    $result = [pscustomobject]@{
                        Policies = Get-BillingUsageSharedPayload -Path '/_api/v2.1/billingPolicies' -CacheKey 'M365AdminCopilotBillingUsage:BillingPolicies'
                        PolicyBudgets = Get-BillingUsageSection -Name BillingPolicyBudgets
                        BillingAccounts = Get-BillingUsageSection -Name BillingAccounts
                        AzureSubscriptions = Get-BillingUsageSection -Name AzureSubscriptions
                    }

                    $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.CopilotBillingUsage.BillingPolicies'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'BillingPolicyBudgets' {
                    $result = Get-BillingUsageSharedPayload -Path '/_api/v2.1/billingPolicies?budgets=true' -CacheKey 'M365AdminCopilotBillingUsage:BillingPolicyBudgets'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'BillingAccounts' {
                    $result = [pscustomobject]@{
                        ShellBillingAccounts = Get-BillingUsageSharedPayload -Path '/admin/api/tenant/billingAccountsWithShell' -CacheKey 'M365AdminCopilotBillingUsage:ShellBillingAccounts'
                        ArmBillingAccounts = Get-BillingUsageSharedPayload -Path '/fd/arm/providers/Microsoft.Billing/billingAccounts?api-version=2020-05-01' -CacheKey 'M365AdminCopilotBillingUsage:ArmBillingAccounts'
                    }

                    $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.CopilotBillingUsage.BillingAccounts'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'AzureSubscriptions' {
                    $result = Get-BillingUsageSharedPayload -Path '/admin/api/tenant/azureSubscriptions' -CacheKey 'M365AdminCopilotBillingUsage:AzureSubscriptions'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'PayAsYouGoServices' {
                    $result = [pscustomobject]@{
                        Policies = Get-BillingUsageSharedPayload -Path '/_api/v2.1/billingPolicies' -CacheKey 'M365AdminCopilotBillingUsage:PayAsYouGoPolicies'
                        CopilotChatPolicy = Get-M365AdminPortalData -Path '/_api/v2.1/billingPolicies?feature=M365CopilotChat' -CacheKey 'M365AdminCopilotBillingUsage:PayAsYouGoCopilotChatPolicy' @portalOptions
                    }

                    $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.CopilotBillingUsage.PayAsYouGoServices'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
                'HighUsageUsers' {
                    $result = [pscustomobject]@{
                        Policies = Get-BillingUsageSharedPayload -Path '/_api/v2.1/billingPolicies' -CacheKey 'M365AdminCopilotBillingUsage:HighUsagePolicies'
                        DataBacked = $false
                        Description = 'The High-usage users tab shows a prerequisite message until at least one Copilot billing policy is connected. No separate high-usage user feed was requested by the current tenant state.'
                    }

                    $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.CopilotBillingUsage.HighUsageUsers'
                    return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
                }
            }
        }

        if ($Name -ne 'All') {
            return Get-BillingUsageSection -Name $Name -Raw:$Raw -RawJson:$RawJson
        }

        $sections = [ordered]@{
            BillingPolicies = Get-BillingUsageSection -Name BillingPolicies
        }
        if ($Raw -or $RawJson) {
            $sections.BillingPolicyBudgets = Get-BillingUsageSection -Name BillingPolicyBudgets
        }
        $sections.PayAsYouGoServices = Get-BillingUsageSection -Name PayAsYouGoServices
        $sections.HighUsageUsers = Get-BillingUsageSection -Name HighUsageUsers
        $sections.BillingAccounts = Get-BillingUsageSection -Name BillingAccounts
        $sections.AzureSubscriptions = Get-BillingUsageSection -Name AzureSubscriptions

        if ($Raw -or $RawJson) {
            $result = Add-M365TypeName -InputObject ([pscustomobject]$sections) -TypeName 'M365Admin.CopilotBillingUsage.Raw'
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }
        return Add-M365TypeName -InputObject ([pscustomobject]$sections) -TypeName 'M365Admin.CopilotBillingUsage'
    }
}
