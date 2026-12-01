function Get-M365PowerPlatformRuleBasedPolicy {
    <#
    .SYNOPSIS
        Reads Power Platform governance policies and environment-group policy assignments.

    .DESCRIPTION
        Uses the public Power Platform governance API version 2024-10-01 to list tenant
        policies, retrieve a policy by ID, or list assignments for an environment group.
        Supply a token for the intended tenant and the https://api.powerplatform.com/.default
        scope. The service enforces access for the caller. Each invocation makes one GET request.

    .PARAMETER AccessToken
        The Power Platform API access token as a SecureString.

    .PARAMETER PolicyId
        The policy ID returned by the tenant policy list.

    .PARAMETER EnvironmentGroupId
        The ID of the environment group whose policy assignments to list.

    .PARAMETER IncludeRuleSetCounts
        Required Boolean for the assignment list. Specify $true to include rule set counts
        or $false to omit them.

    .PARAMETER Raw
        Returns the Power Platform response as received.

    .PARAMETER RawJson
        Returns the Power Platform response as formatted JSON.

    .EXAMPLE
        Get-M365PowerPlatformRuleBasedPolicy -AccessToken $powerPlatformToken

        Lists tenant policies in a response with a value array.

    .EXAMPLE
        Get-M365PowerPlatformRuleBasedPolicy -AccessToken $powerPlatformToken -PolicyId $policyId

        Retrieves one policy, including rule sets and metadata.

    .EXAMPLE
        Get-M365PowerPlatformRuleBasedPolicy -AccessToken $powerPlatformToken -EnvironmentGroupId $groupId -IncludeRuleSetCounts $false

        Lists environment-group assignments in a response with a value array.

    .OUTPUTS
        Object
        Returns a policy object or a collection response containing a value array.
    #>
    [CmdletBinding(DefaultParameterSetName = 'List', PositionalBinding = $false)]
    param (
        [Parameter(Mandatory)]
        [securestring]$AccessToken,

        [Parameter(Mandatory, ParameterSetName = 'GetById')]
        [ValidateScript({ $_ -eq $_.Trim() -and $_ -notin '.', '..' -and $_ -notmatch '[/\\%?#\p{Cc}]' })]
        [string]$PolicyId,

        [Parameter(Mandatory, ParameterSetName = 'ListGroupAssignments')]
        [ValidateScript({ $_ -eq $_.Trim() -and $_ -notin '.', '..' -and $_ -notmatch '[/\\%?#\p{Cc}]' })]
        [string]$EnvironmentGroupId,

        [Parameter(Mandatory, ParameterSetName = 'ListGroupAssignments')]
        [bool]$IncludeRuleSetCounts,

        [switch]$Raw,

        [switch]$RawJson
    )

    process {
        $collectionUri = 'https://api.powerplatform.com/governance/ruleBasedPolicies'
        $endpoint = "${collectionUri}?api-version=2024-10-01"
        $typeName = 'M365PowerPlatform.RuleBasedPolicyList'
        switch ($PSCmdlet.ParameterSetName) {
            'GetById' {
                $encodedId = [uri]::EscapeDataString($PolicyId)
                $endpoint = "$collectionUri/${encodedId}?api-version=2024-10-01"
                $typeName = 'M365PowerPlatform.RuleBasedPolicy'
            }
            'ListGroupAssignments' {
                $encodedId = [uri]::EscapeDataString($EnvironmentGroupId)
                $counts = $IncludeRuleSetCounts.ToString().ToLowerInvariant()
                $endpoint = "$collectionUri/environmentGroups/$encodedId/assignments?includeRuleSetCounts=$counts&api-version=2024-10-01"
                $typeName = 'M365PowerPlatform.RuleBasedPolicyAssignmentList'
            }
        }

        try {
            $result = Invoke-RestMethod -Uri $endpoint -Method Get -Authentication Bearer -Token $AccessToken -MaximumRedirection 0 -ErrorAction Stop -Debug:$false -Verbose:$false
        }
        catch {
            throw "Failed to read Power Platform governance policies. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName $typeName
    }
}
