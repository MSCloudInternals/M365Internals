function Get-M365AdminManagedApp {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 managed apps from Power Platform inventory.

    .DESCRIPTION
        Queries the Microsoft app subtype used by Apps > All apps > Managed apps. Supply a
        delegated Power Platform token for the intended tenant. Results are ordered by resource ID.

    .PARAMETER AccessToken
        The delegated Power Platform API access token as a SecureString.

    .PARAMETER Top
        The maximum number of apps to return in one page. Defaults to 100.

    .PARAMETER SkipToken
        The continuation token from the previous response's skipToken field. Use the same
        Top value when requesting a subsequent page.

    .PARAMETER Raw
        Returns the Power Platform response without adding a module type name.

    .PARAMETER RawJson
        Returns the Power Platform response as formatted JSON.

    .EXAMPLE
        Get-M365AdminManagedApp -AccessToken $powerPlatformToken

        Retrieves the first page of Microsoft 365 managed apps.

    .OUTPUTS
        Object
        Returns a Power Platform inventory envelope with the apps in its data array.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param (
        [Parameter(Mandatory)]
        [securestring]$AccessToken,

        [ValidateRange(1, 1000)]
        [int]$Top = 100,

        [ValidateNotNullOrWhiteSpace()]
        [string]$SkipToken,

        [switch]$Raw,

        [switch]$RawJson
    )

    process {
        $options = @{ Top = $Top }
        if ($PSBoundParameters.ContainsKey('SkipToken')) {
            $options.SkipToken = $SkipToken
        }

        $query = @{
            TableName = 'PowerPlatformResources'
            Clauses = @(
                [ordered]@{
                    '$type' = 'where'
                    FieldName = 'type'
                    Operator = 'in~'
                    Values = @("'microsoft.powerapps/apps'")
                }
                [ordered]@{
                    '$type' = 'where'
                    FieldName = 'properties.subType'
                    Operator = '=='
                    Values = @("'microsoftApp'")
                }
                [ordered]@{
                    '$type' = 'orderby'
                    FieldNamesAscDesc = @{ name = 'asc' }
                }
            )
            Options = $options
        }

        try {
            $uri = 'https://api.powerplatform.com/resourcequery/resources/query?api-version=2024-10-01'
            $result = Invoke-RestMethod -Uri $uri -Method Post -ContentType 'application/json' -Body ($query | ConvertTo-Json -Depth 10 -Compress) -Authentication Bearer -Token $AccessToken -MaximumRedirection 0 -ErrorAction Stop -Debug:$false -Verbose:$false
        }
        catch {
            throw "Failed to retrieve Power Platform managed apps. $(Get-M365SafeFailureDetail -ErrorRecord $_)"
        }

        if ($null -eq $result -or $Raw -or $RawJson) {
            return Resolve-M365AdminOutput -RawValue $result -Raw:$Raw -RawJson:$RawJson
        }

        return Add-M365TypeName -InputObject ($result.PSObject.Copy()) -TypeName 'M365Admin.ManagedApp'
    }
}
