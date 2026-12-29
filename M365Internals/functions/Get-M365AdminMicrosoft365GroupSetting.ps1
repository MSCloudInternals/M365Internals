function Get-M365AdminMicrosoft365GroupSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 Groups settings from the Org settings experience.

    .DESCRIPTION
        Reads the combined payloads used by the Microsoft 365 Groups Org settings flyout,
        including guest access and ownerless group policy data.

    .PARAMETER Name
        The Microsoft 365 Groups payload to retrieve.

    .PARAMETER Force
        Bypasses the cache and forces a fresh retrieval.

    .PARAMETER Raw
        Returns the raw Microsoft 365 Groups payload for the selected view.

    .PARAMETER RawJson
        Returns the raw Microsoft 365 Groups payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminMicrosoft365GroupSetting

        Retrieves the full Microsoft 365 Groups settings payload set.

    .OUTPUTS
        Object
        Returns the selected Microsoft 365 Groups payload.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [ValidateSet('All', 'GuestAccess', 'GuestUserPolicy', 'OwnerlessGroupPolicy')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $tenantId = Get-M365PortalTenantId

        function Get-OwnerlessGroupPolicyResult {
            try {
                $ownerless = Get-M365AdminSettingDefinition -Name OwnerlessGroupPolicy -TenantId $tenantId
                $result = Get-M365AdminPortalData -Path $ownerless.Path -CacheKey 'M365AdminMicrosoft365GroupSetting:OwnerlessGroupPolicy' -Force:$Force
                if ($null -ne $result) {
                    return $result
                }
            }
            catch {
                if ($_.Exception.Message -notmatch '404') {
                    throw
                }
            }

            New-M365AdminUnavailableResult -Name 'OwnerlessGroupPolicy' -Description 'The ownerless groups policy has not been initialized in the current tenant.' -Reason 'Optional'
        }

        switch ($Name) {
            'All' {
                $access = Get-M365AdminSettingDefinition -Name GuestAccess
                $policy = Get-M365AdminSettingDefinition -Name GuestUserPolicy
                $guestAccess = Get-M365AdminPortalData -Path $access.Path -CacheKey 'M365AdminMicrosoft365GroupSetting:GuestAccess' -Force:$Force
                $guestUserPolicy = Get-M365AdminPortalData -Path $policy.Path -CacheKey 'M365AdminMicrosoft365GroupSetting:GuestUserPolicy' -Force:$Force
                $ownerlessGroupPolicy = Get-OwnerlessGroupPolicyResult

                $result = [pscustomobject]@{
                    GuestAccess          = $guestAccess
                    GuestUserPolicy      = $guestUserPolicy
                    OwnerlessGroupPolicy = $ownerlessGroupPolicy
                }

                $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.Microsoft365GroupSetting'
                return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
            }
            'OwnerlessGroupPolicy' {
                return Resolve-M365AdminOutput -DefaultValue (Get-OwnerlessGroupPolicyResult) -Raw:$Raw -RawJson:$RawJson
            }
        }

        $definition = Get-M365AdminSettingDefinition -Name $Name
        $result = Get-M365AdminPortalData -Path $definition.Path -CacheKey "M365AdminMicrosoft365GroupSetting:$Name" -Force:$Force
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}