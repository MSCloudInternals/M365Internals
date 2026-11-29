function Get-M365AdminCopilotCreditCost {
    <#
    .SYNOPSIS
        Estimates the cost of a quantity of Copilot AI credits.

    .DESCRIPTION
        Retrieves the estimate from the Copilot Cost management calculator.

    .PARAMETER AiCredit
        Number of AI credits to use in the calculator.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the portal response envelope.

    .PARAMETER RawJson
        Returns the portal response envelope as formatted JSON.

    .EXAMPLE
        Get-M365AdminCopilotCreditCost -AiCredit 1000

        Retrieves the estimate for 1,000 AI credits.

    .OUTPUTS
        Object
        Returns the calculator response, including its costInUSD field.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Estimate')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Estimate')]
        [ValidateRange('NonNegative')]
        [int]$AiCredit,

        [switch]$Force,
        [switch]$Raw,
        [switch]$RawJson
    )

    process {
        $body = @{ aiCredit = $AiCredit }
        $headers = @{ 'x-adminapp-request' = '/copilot/costmanagement/overview' }
        $result = Get-M365AdminPortalData -Path '/admin/api/neptunelicensing/aicost/converttocost' -Method Post -Body $body -Headers $headers -CacheKey "M365AdminCopilotCreditCost:$AiCredit" -Force:$Force
        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.CopilotCreditCost'
    }
}
